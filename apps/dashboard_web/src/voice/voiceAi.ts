import type { DashboardApiClient } from '../api/client';

export type VoiceLang = 'ta' | 'en';

export interface WavRecordingSession {
  stop: () => Promise<Blob>;
  cancel: () => void;
}

interface BrowserSpeechRecognitionEvent {
  results: {
    [index: number]: {
      [index: number]: { transcript: string };
    };
  };
}

interface BrowserSpeechRecognition {
  lang: string;
  interimResults: boolean;
  maxAlternatives: number;
  continuous: boolean;
  onresult: ((event: BrowserSpeechRecognitionEvent) => void) | null;
  onerror: ((event: { error: string }) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop: () => void;
  abort: () => void;
}

type SpeechRecognitionCtor = new () => BrowserSpeechRecognition;

const TARGET_SAMPLE_RATE = 16_000;
const MAX_RECORDING_MS = 14_000;

let activeAudio: HTMLAudioElement | null = null;

function downsampleTo16k(input: Float32Array, inputRate: number): Int16Array {
  if (inputRate === TARGET_SAMPLE_RATE) {
    const out = new Int16Array(input.length);
    for (let i = 0; i < input.length; i += 1) {
      const clamped = Math.max(-1, Math.min(1, input[i]));
      out[i] = clamped < 0 ? clamped * 0x8000 : clamped * 0x7fff;
    }
    return out;
  }
  const ratio = inputRate / TARGET_SAMPLE_RATE;
  const outLength = Math.max(1, Math.floor(input.length / ratio));
  const out = new Int16Array(outLength);
  for (let i = 0; i < outLength; i += 1) {
    const start = Math.floor(i * ratio);
    const end = Math.min(input.length, Math.floor((i + 1) * ratio));
    let sum = 0;
    let count = 0;
    for (let j = start; j < end; j += 1) {
      sum += input[j];
      count += 1;
    }
    const sample = count > 0 ? sum / count : input[start] ?? 0;
    const clamped = Math.max(-1, Math.min(1, sample));
    out[i] = clamped < 0 ? clamped * 0x8000 : clamped * 0x7fff;
  }
  return out;
}

function encodeMonoWav(pcm: Int16Array, sampleRate = TARGET_SAMPLE_RATE): Blob {
  const dataBytes = pcm.length * 2;
  const buffer = new ArrayBuffer(44 + dataBytes);
  const view = new DataView(buffer);

  const writeStr = (offset: number, s: string) => {
    for (let i = 0; i < s.length; i += 1) {
      view.setUint8(offset + i, s.charCodeAt(i));
    }
  };

  writeStr(0, 'RIFF');
  view.setUint32(4, 36 + dataBytes, true);
  writeStr(8, 'WAVE');
  writeStr(12, 'fmt ');
  view.setUint32(16, 16, true); // PCM chunk size
  view.setUint16(20, 1, true); // PCM format
  view.setUint16(22, 1, true); // Mono
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true); // Byte rate
  view.setUint16(32, 2, true); // Block align
  view.setUint16(34, 16, true); // Bits per sample
  writeStr(36, 'data');
  view.setUint32(40, dataBytes, true);

  let offset = 44;
  for (let i = 0; i < pcm.length; i += 1) {
    view.setInt16(offset, pcm[i], true);
    offset += 2;
  }
  return new Blob([buffer], { type: 'audio/wav' });
}

export function canRecordMicrophone(): boolean {
  return (
    typeof navigator !== 'undefined' &&
    Boolean(navigator.mediaDevices?.getUserMedia) &&
    typeof window !== 'undefined' &&
    Boolean(window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext)
  );
}

export function getBrowserSpeechRecognitionCtor(): SpeechRecognitionCtor | null {
  if (typeof window === 'undefined') return null;
  const w = window as unknown as {
    SpeechRecognition?: SpeechRecognitionCtor;
    webkitSpeechRecognition?: SpeechRecognitionCtor;
  };
  return w.SpeechRecognition ?? w.webkitSpeechRecognition ?? null;
}

export interface WavRecordingOptions {
  onAutoStop?: () => void;
  onLevel?: (level01: number) => void;
  autoStopOnSilence?: boolean;
  silenceMs?: number;
}

export async function startWavRecording(
  optsOrCallback?: (() => void) | WavRecordingOptions,
): Promise<WavRecordingSession> {
  const opts: WavRecordingOptions =
    typeof optsOrCallback === 'function' ? { onAutoStop: optsOrCallback } : (optsOrCallback ?? {});
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: {
      channelCount: 1,
      echoCancellation: true,
      noiseSuppression: true,
    },
  });

  const AudioCtx =
    window.AudioContext ||
    (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
  const ctx = new AudioCtx();
  const source = ctx.createMediaStreamSource(stream);
  const processor = ctx.createScriptProcessor(4096, 1, 1);
  const chunks: Float32Array[] = [];
  let closed = false;
  let heardSpeech = false;
  let silenceStartMs: number | null = null;
  let autoTriggered = false;
  const silenceLimitMs = opts.silenceMs ?? 1600;
  const speechThreshold = 0.022;

  processor.onaudioprocess = (event) => {
    if (closed) return;
    const channelData = event.inputBuffer.getChannelData(0);
    chunks.push(new Float32Array(channelData));

    let sumSq = 0;
    for (let i = 0; i < channelData.length; i += 1) {
      sumSq += channelData[i] * channelData[i];
    }
    const rms = Math.sqrt(sumSq / Math.max(1, channelData.length));
    const normalized = Math.min(1, rms * 8);
    opts.onLevel?.(normalized);

    if (opts.autoStopOnSilence && !autoTriggered) {
      const now = Date.now();
      if (rms >= speechThreshold) {
        heardSpeech = true;
        silenceStartMs = null;
      } else if (heardSpeech) {
        if (silenceStartMs === null) {
          silenceStartMs = now;
        } else if (now - silenceStartMs >= silenceLimitMs) {
          autoTriggered = true;
          opts.onAutoStop?.();
        }
      }
    }
  };

  source.connect(processor);
  processor.connect(ctx.destination);

  const maxTimer = window.setTimeout(() => {
    if (!closed && !autoTriggered) {
      autoTriggered = true;
      opts.onAutoStop?.();
    }
  }, MAX_RECORDING_MS);

  const cleanup = async () => {
    if (closed) return;
    closed = true;
    window.clearTimeout(maxTimer);
    processor.disconnect();
    source.disconnect();
    for (const track of stream.getTracks()) {
      track.stop();
    }
    try {
      await ctx.close();
    } catch {
      // Ignore already-closed AudioContext
    }
  };

  return {
    stop: async () => {
      const sampleRate = ctx.sampleRate || 48_000;
      await cleanup();
      const totalSamples = chunks.reduce((sum, c) => sum + c.length, 0);
      const merged = new Float32Array(totalSamples);
      let cursor = 0;
      for (const c of chunks) {
        merged.set(c, cursor);
        cursor += c.length;
      }
      const pcm = downsampleTo16k(merged, sampleRate);
      // Trim to <= 14.5 seconds max to guarantee server <= 15s WAV guard.
      const maxFrames = Math.floor(TARGET_SAMPLE_RATE * 14.5);
      const trimmed = pcm.length > maxFrames ? pcm.subarray(0, maxFrames) : pcm;
      return encodeMonoWav(trimmed, TARGET_SAMPLE_RATE);
    },
    cancel: () => {
      void cleanup();
    },
  };
}

export function listenWithBrowserSpeech(language: VoiceLang): {
  promise: Promise<string>;
  stop: () => void;
} {
  const Ctor = getBrowserSpeechRecognitionCtor();
  if (!Ctor) {
    return {
      promise: Promise.reject(new Error('Browser speech recognition is not supported.')),
      stop: () => {},
    };
  }
  const recognition = new Ctor();
  recognition.lang = language === 'ta' ? 'ta-IN' : 'en-IN';
  recognition.interimResults = false;
  recognition.maxAlternatives = 1;
  recognition.continuous = false;

  const promise = new Promise<string>((resolve, reject) => {
    let resolved = false;
    recognition.onresult = (event) => {
      const transcript = event.results?.[0]?.[0]?.transcript?.trim() ?? '';
      resolved = true;
      resolve(transcript);
    };
    recognition.onerror = (event) => {
      if (!resolved) {
        resolved = true;
        reject(new Error(event.error || 'Speech recognition failed.'));
      }
    };
    recognition.onend = () => {
      if (!resolved) {
        resolved = true;
        resolve('');
      }
    };
    try {
      recognition.start();
    } catch (err) {
      resolved = true;
      reject(err instanceof Error ? err : new Error(String(err)));
    }
  });

  return {
    promise,
    stop: () => {
      try {
        recognition.stop();
      } catch {
        // Ignore stop errors
      }
    },
  };
}

export function stopSpeaking(): void {
  if (activeAudio) {
    try {
      activeAudio.pause();
      activeAudio.currentTime = 0;
    } catch {
      // Ignore audio pause errors
    }
    activeAudio = null;
  }
  if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
    try {
      window.speechSynthesis.cancel();
    } catch {
      // Ignore speechSynthesis cancel errors
    }
  }
}

export async function speakText(params: {
  text: string;
  language: VoiceLang;
  api?: DashboardApiClient;
  onStart?: () => void;
  onEnd?: () => void;
}): Promise<void> {
  const clean = params.text.trim();
  if (!clean) return;
  stopSpeaking();

  // 1. Try server TTS first (Sarvam Bulbul natural Tamil/English voice when configured).
  if (params.api?.speechTts) {
    try {
      const tts = await params.api.speechTts({
        text: clean.slice(0, 880),
        sourceLanguage: params.language,
        language: params.language,
        pace: 0.95,
      });
      if (tts.audio_base64) {
        const audio = new Audio(`data:${tts.mime_type || 'audio/wav'};base64,${tts.audio_base64}`);
        activeAudio = audio;
        audio.onended = () => {
          if (activeAudio === audio) activeAudio = null;
          params.onEnd?.();
        };
        audio.onerror = () => {
          if (activeAudio === audio) activeAudio = null;
          params.onEnd?.();
        };
        params.onStart?.();
        await audio.play();
        return;
      }
    } catch {
      // Fall back smoothly to browser speechSynthesis
    }
  }

  // 2. Browser SpeechSynthesis fallback (works offline & when Sarvam key is not configured).
  if (typeof window === 'undefined' || !('speechSynthesis' in window) || typeof SpeechSynthesisUtterance === 'undefined') {
    params.onEnd?.();
    return;
  }

  try {
    const utterance = new SpeechSynthesisUtterance(clean);
    const targetPrefix = params.language === 'ta' ? 'ta' : 'en';
    utterance.lang = params.language === 'ta' ? 'ta-IN' : 'en-IN';
    utterance.rate = 0.98;
    const voices = window.speechSynthesis.getVoices();
    const preferred =
      voices.find((v) => v.lang.toLowerCase() === utterance.lang.toLowerCase()) ??
      voices.find((v) => v.lang.toLowerCase().startsWith(targetPrefix));
    if (preferred) {
      utterance.voice = preferred;
    }
    utterance.onstart = () => params.onStart?.();
    utterance.onend = () => params.onEnd?.();
    utterance.onerror = () => params.onEnd?.();
    params.onStart?.();
    window.speechSynthesis.speak(utterance);
  } catch {
    params.onEnd?.();
  }
}
