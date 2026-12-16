import { useQueryClient } from '@tanstack/react-query';
import {
  Check,
  CheckCircle2,
  Download,
  Loader2,
  Megaphone,
  Mic,
  PhoneCall,
  PhoneOff,
  Send,
  Smartphone,
  Sparkles,
  Square,
  Volume2,
  VolumeX,
  Wrench,
  X,
} from 'lucide-react';
import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { ApiError, type ChatHistoryTurnDto, type DashboardSummaryDto } from '../api/types';
import { useApp } from '../context/AppContext';
import { getTranslations } from '../i18n/translations';
import {
  canRecordMicrophone,
  getBrowserSpeechRecognitionCtor,
  listenWithBrowserSpeech,
  speakText,
  startWavRecording,
  stopSpeaking,
  type WavRecordingSession,
} from '../voice/voiceAi';

const QUICK_CHIPS = [
  'How is our current order progressing?',
  'Suggest a plan to meet the deadline.',
  "Summarize this month's earnings.",
  'Log Meena 8 bags and Revathi 6 bags today.',
] as const;

interface ReassignmentMove {
  from_member_id?: string;
  from_name?: string;
  to_member_id?: string;
  to_name?: string;
  units?: number;
}

function providerFooterLabel(provider: string | null): string | null {
  switch (provider) {
    case 'lyzr':
      return 'Kuralvi AI - Lyzr';
    case 'groq':
      return 'Groq (fallback)';
    case 'static':
      return 'Static fallback (AI unreachable)';
    default:
      return null;
  }
}

function formatToolLabel(name: string, isTa: boolean): string {
  switch (name) {
    case 'get_order_status':
      return isTa ? 'ஆர்டர் நிலை' : 'Checked orders';
    case 'get_member_progress':
      return isTa ? 'உறுப்பினர் நிலை' : 'Checked progress';
    case 'get_month_earnings':
      return isTa ? 'மாத வருமானம்' : 'Checked earnings';
    case 'suggest_plan_to_meet_deadline':
      return isTa ? 'மறுபகிர்வு திட்டம்' : 'Reassignment plan';
    case 'draft_announcement':
      return isTa ? 'குழு அறிவிப்பு' : 'Drafted announcement';
    case 'trigger_leader_workflow':
      return isTa ? 'தானியங்கி பணிப்பாய்வு' : 'Ran leader workflow';
    case 'lyzr_coordinator':
      return isTa ? 'Lyzr ஒருங்கிணைப்பாளர்' : 'Lyzr coordinator';
    default:
      return name;
  }
}

const WAVE_BAR_WEIGHTS = [0.35, 0.65, 0.9, 1, 0.8, 0.95, 0.7, 0.5, 0.35];

export function AiCoordinatorRail({
  summary,
  autoStartVoice = false,
  onClose,
}: {
  summary?: DashboardSummaryDto;
  autoStartVoice?: boolean;
  onClose?: () => void;
}) {
  const {
    api,
    locale,
    isOnline,
    chatMessages,
    addChatMessage,
    markSentToPhone,
    markProposalDecision,
    lastAiProvider,
    setLastAiProvider,
  } = useApp();
  const t = getTranslations(locale);
  const queryClient = useQueryClient();
  const [input, setInput] = useState('');
  const [sending, setSending] = useState(false);
  const [errorText, setErrorText] = useState<string | null>(null);

  // Voice AI & Live Conversation Call state
  const [autoSpeak, setAutoSpeak] = useState(true);
  const [liveCallActive, setLiveCallActive] = useState(false);
  const [voiceState, setVoiceState] = useState<'idle' | 'listening' | 'transcribing'>('idle');
  const [listenSeconds, setListenSeconds] = useState(0);
  const [micLevel, setMicLevel] = useState(0);
  const [speakingMsgId, setSpeakingMsgId] = useState<string | null>(null);
  const [decidingId, setDecidingId] = useState<string | null>(null);

  const wavSessionRef = useRef<WavRecordingSession | null>(null);
  const browserSpeechStopRef = useRef<(() => void) | null>(null);
  const timerRef = useRef<number | null>(null);
  const voiceStateRef = useRef(voiceState);
  voiceStateRef.current = voiceState;
  const liveCallRef = useRef(liveCallActive);
  liveCallRef.current = liveCallActive;
  const chatRef = useRef(chatMessages);
  chatRef.current = chatMessages;
  const messagesEndRef = useRef<HTMLDivElement | null>(null);
  const autoStartedRef = useRef(false);

  const isTa = locale === 'ta';
  const consented = summary?.group.cloud_ai_consented ?? true;
  const canQueryAi = isOnline && consented && !sending && voiceState === 'idle';
  const voiceSupported =
    canRecordMicrophone() || Boolean(getBrowserSpeechRecognitionCtor());
  const footer = providerFooterLabel(lastAiProvider);

  const clearListenTimer = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearInterval(timerRef.current);
      timerRef.current = null;
    }
    setListenSeconds(0);
    setMicLevel(0);
  }, []);

  const stopAllAudioAndMic = useCallback(() => {
    clearListenTimer();
    wavSessionRef.current?.cancel();
    wavSessionRef.current = null;
    browserSpeechStopRef.current?.();
    browserSpeechStopRef.current = null;
    stopSpeaking();
    setVoiceState('idle');
    setSpeakingMsgId(null);
  }, [clearListenTimer]);

  useEffect(() => {
    return () => {
      liveCallRef.current = false;
      stopAllAudioAndMic();
    };
  }, [stopAllAudioAndMic]);

  useEffect(() => {
    if (typeof messagesEndRef.current?.scrollIntoView === 'function') {
      messagesEndRef.current.scrollIntoView({ behavior: 'smooth' });
    }
  }, [chatMessages.length, sending, voiceState]);

  const startListeningTurnRef = useRef<((handsFree: boolean) => Promise<void>) | null>(null);

  const playMessageVoice = useCallback(
    (msgId: string, text: string, opts?: { continueLiveCall?: boolean }) => {
      if (speakingMsgId === msgId && !opts?.continueLiveCall) {
        stopSpeaking();
        setSpeakingMsgId(null);
        return;
      }
      void speakText({
        text,
        language: locale,
        api: isOnline ? api : undefined,
        onStart: () => setSpeakingMsgId(msgId),
        onEnd: () => {
          setSpeakingMsgId((curr) => (curr === msgId ? null : curr));
          if (opts?.continueLiveCall && liveCallRef.current) {
            window.setTimeout(() => {
              if (liveCallRef.current && voiceStateRef.current === 'idle') {
                void startListeningTurnRef.current?.(true);
              }
            }, 350);
          }
        },
      });
    },
    [api, isOnline, locale, speakingMsgId],
  );

  const sendPrompt = useCallback(
    async (raw: string, opts?: { forceSpeak?: boolean; fromLiveCall?: boolean }) => {
      const text = raw.trim();
      if (!text || !isOnline || !consented) return;

      stopSpeaking();
      setSpeakingMsgId(null);

      const history: ChatHistoryTurnDto[] = chatRef.current.slice(-8).map((m) => ({
        role: m.isUser ? 'user' : 'assistant',
        content: isTa ? m.textTa : m.textEn,
      }));

      const now = Date.now();
      addChatMessage({
        id: `u_${now}_${Math.random().toString(36).slice(2, 6)}`,
        isUser: true,
        textTa: text,
        textEn: text,
        timestampMs: now,
        citations: [],
        suggestPlan: null,
        proposalId: null,
        sentToPhone: false,
      });
      setInput('');
      setSending(true);
      setErrorText(null);

      try {
        const res = await api.aiChat({ message: text, history });
        setLastAiProvider(res.provider);
        const replyId = `a_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`;
        addChatMessage({
          id: replyId,
          isUser: false,
          textTa: res.answer_ta,
          textEn: res.answer_en,
          timestampMs: Date.now(),
          citations: res.citations,
          suggestPlan: res.suggest_plan,
          proposalId: res.proposal_id,
          toolsUsed: res.tools_used ?? [],
          workflowResult: res.workflow_result ?? null,
          provider: res.provider,
          sentToPhone: false,
        });
        if (res.proposal_id) {
          void queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] });
        }
        const shouldSpeak = Boolean(opts?.forceSpeak || opts?.fromLiveCall || autoSpeak);
        if (shouldSpeak) {
          const spoken = isTa ? res.answer_ta : res.answer_en;
          playMessageVoice(replyId, spoken, {
            continueLiveCall: Boolean(opts?.fromLiveCall || liveCallRef.current),
          });
        }
      } catch (err) {
        if (err instanceof ApiError) {
          setErrorText(isTa ? err.messageTa : err.message);
        } else {
          setErrorText(err instanceof Error ? err.message : String(err));
        }
      } finally {
        setSending(false);
      }
    },
    [addChatMessage, api, autoSpeak, consented, isOnline, isTa, playMessageVoice, queryClient, setLastAiProvider],
  );

  const stopAndTranscribeWav = useCallback(
    async (fromLiveCall: boolean) => {
      const session = wavSessionRef.current;
      if (!session) return;
      wavSessionRef.current = null;
      clearListenTimer();
      setVoiceState('transcribing');

      try {
        const wavBlob = await session.stop();
        if (api.speechStt) {
          const stt = await api.speechStt({
            audioBlob: wavBlob,
            language: locale,
          });
          const transcript = (stt.transcript || stt.command_text || '').trim();
          setVoiceState('idle');
          if (!transcript) {
            if (fromLiveCall && liveCallRef.current) {
              void startListeningTurnRef.current?.(true);
              return;
            }
            setErrorText(
              isTa
                ? 'குரல் தெளிவாகக் கேட்கவில்லை. மீண்டும் பேசுங்கள்.'
                : 'Did not catch that clearly. Please tap the mic and speak again.',
            );
            return;
          }
          await sendPrompt(transcript, { forceSpeak: true, fromLiveCall });
          return;
        }
        setVoiceState('idle');
      } catch (err) {
        setVoiceState('idle');
        if (err instanceof ApiError) {
          setErrorText(isTa ? err.messageTa : err.message);
        } else {
          setErrorText(
            isTa
              ? 'குரல் உணர்தல் தோல்வியடைந்தது. மீண்டும் முயற்சிக்கவும்.'
              : err instanceof Error
                ? err.message
                : 'Voice recognition failed. Please try again.',
          );
        }
      }
    },
    [api, clearListenTimer, isTa, locale, sendPrompt],
  );

  const startListeningTurn = useCallback(
    async (handsFree: boolean) => {
      if (!isOnline || !consented || voiceStateRef.current !== 'idle') return;
      setErrorText(null);
      stopSpeaking();
      setSpeakingMsgId(null);

      if (api.speechStt && canRecordMicrophone()) {
        try {
          const session = await startWavRecording({
            autoStopOnSilence: handsFree,
            silenceMs: 1600,
            onLevel: (lvl) => setMicLevel(lvl),
            onAutoStop: () => {
              if (voiceStateRef.current === 'listening') {
                void stopAndTranscribeWav(handsFree);
              }
            },
          });
          wavSessionRef.current = session;
          setVoiceState('listening');
          setListenSeconds(0);
          timerRef.current = window.setInterval(() => {
            setListenSeconds((prev) => prev + 1);
          }, 1000);
          return;
        } catch (err) {
          if (!getBrowserSpeechRecognitionCtor()) {
            setLiveCallActive(false);
            liveCallRef.current = false;
            setErrorText(
              isTa
                ? 'மைக்ரோஃபோன் அனுமதி தேவை.'
                : err instanceof Error
                  ? `Microphone error: ${err.message}`
                  : 'Microphone permission is required.',
            );
            return;
          }
        }
      }

      if (getBrowserSpeechRecognitionCtor()) {
        setVoiceState('listening');
        setListenSeconds(0);
        timerRef.current = window.setInterval(() => {
          setListenSeconds((prev) => prev + 1);
          setMicLevel(0.45 + Math.random() * 0.45);
        }, 500);
        const handle = listenWithBrowserSpeech(locale);
        browserSpeechStopRef.current = handle.stop;
        try {
          const transcript = await handle.promise;
          browserSpeechStopRef.current = null;
          clearListenTimer();
          setVoiceState('idle');
          if (transcript.trim()) {
            await sendPrompt(transcript, { forceSpeak: true, fromLiveCall: handsFree });
          } else if (handsFree && liveCallRef.current) {
            void startListeningTurnRef.current?.(true);
          } else {
            setErrorText(
              isTa
                ? 'குரல் கேட்கவில்லை. மீண்டும் முயற்சிக்கவும்.'
                : 'No speech detected. Tap the mic and try again.',
            );
          }
        } catch (err) {
          browserSpeechStopRef.current = null;
          clearListenTimer();
          setVoiceState('idle');
          setErrorText(err instanceof Error ? err.message : 'Speech recognition failed.');
        }
        return;
      }

      setLiveCallActive(false);
      liveCallRef.current = false;
      setErrorText(
        isTa
          ? 'இந்த உலாவியில் குரல் உள்ளீடு ஆதரிக்கப்படவில்லை.'
          : 'Voice input is not supported in this browser.',
      );
    },
    [api.speechStt, clearListenTimer, consented, isOnline, isTa, locale, sendPrompt, stopAndTranscribeWav],
  );

  startListeningTurnRef.current = startListeningTurn;

  const startLiveVoiceCall = useCallback(() => {
    if (!isOnline || !consented || !voiceSupported) return;
    setAutoSpeak(true);
    setLiveCallActive(true);
    liveCallRef.current = true;
    setErrorText(null);
    const greeting = isTa
      ? 'வணக்கம் கவிதா! நான் குரல்வி. உங்கள் குழுவுக்காக இன்று என்ன செய்ய வேண்டும்?'
      : 'Vanakkam Kavitha! I am Kuralvi. What would you like me to handle for your group today?';
    playMessageVoice('live_greeting', greeting, { continueLiveCall: true });
  }, [consented, isOnline, isTa, playMessageVoice, voiceSupported]);

  const endLiveVoiceCall = useCallback(() => {
    setLiveCallActive(false);
    liveCallRef.current = false;
    stopAllAudioAndMic();
  }, [stopAllAudioAndMic]);

  useEffect(() => {
    if (autoStartVoice && !autoStartedRef.current && isOnline && consented && voiceSupported) {
      autoStartedRef.current = true;
      startLiveVoiceCall();
    }
  }, [autoStartVoice, consented, isOnline, startLiveVoiceCall, voiceSupported]);

  async function handleMicToggle() {
    if (!isOnline || !consented || sending) return;
    if (voiceState === 'listening') {
      if (wavSessionRef.current) {
        await stopAndTranscribeWav(liveCallRef.current);
      } else if (browserSpeechStopRef.current) {
        browserSpeechStopRef.current();
        browserSpeechStopRef.current = null;
        clearListenTimer();
        setVoiceState('idle');
      }
      return;
    }
    await startListeningTurn(liveCallRef.current);
  }

  function handleInterruptAndSpeak() {
    stopSpeaking();
    setSpeakingMsgId(null);
    void startListeningTurn(true);
  }

  function handleDownloadCsv(csvText: string, filename: string) {
    const blob = new Blob([csvText], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    URL.revokeObjectURL(url);
  }

  async function handleProposalDecision(
    msgId: string,
    proposalId: string,
    decision: 'approved' | 'dismissed',
    kind: string,
  ) {
    if (decidingId) return;
    setDecidingId(proposalId);
    setErrorText(null);
    try {
      await api.decideProposal(proposalId, decision);
      markProposalDecision(msgId, decision);
      void queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] });
      void queryClient.invalidateQueries({ queryKey: ['orders'] });
      void queryClient.invalidateQueries({ queryKey: ['order-detail'] });
      void queryClient.invalidateQueries({ queryKey: ['members'] });
      void queryClient.invalidateQueries({ queryKey: ['ledgers'] });
      void queryClient.invalidateQueries({ queryKey: ['announcements'] });
      void queryClient.invalidateQueries({ queryKey: ['inventory'] });
      void queryClient.invalidateQueries({ queryKey: ['audit'] });
      if ((autoSpeak || liveCallRef.current) && decision === 'approved') {
        const confirmText =
          kind === 'announcement'
            ? isTa
              ? 'குழு அறிவிப்பு அனுப்பப்பட்டது.'
              : 'Group announcement approved and broadcast to all members.'
            : isTa
              ? 'செயல் ஏற்கப்பட்டு டாஷ்போர்டு புதுப்பிக்கப்பட்டது.'
              : 'Approved and executed! Your dashboard is updated. Anything else I can help with?';
        playMessageVoice(`${msgId}_confirm`, confirmText, {
          continueLiveCall: liveCallRef.current,
        });
      }
    } catch (err) {
      if (err instanceof ApiError) {
        setErrorText(isTa ? err.messageTa : err.message);
      } else {
        setErrorText(err instanceof Error ? err.message : String(err));
      }
    } finally {
      setDecidingId(null);
    }
  }

  function handleSubmit(e: FormEvent) {
    e.preventDefault();
    void sendPrompt(input);
  }

  return (
    <aside
      aria-label={t.w09.title}
      className="flex h-full w-full flex-col bg-white"
      style={{ borderColor: 'var(--border)' }}
    >
      <div
        className="flex items-center justify-between border-b px-4 py-3"
        style={{
          backgroundColor: 'var(--primary-50)',
          borderColor: 'var(--border)',
        }}
      >
        <div className="flex items-center gap-2">
          <Sparkles
            className="h-5 w-5"
            style={{ color: 'var(--primary-700)' }}
            aria-hidden="true"
          />
          <div>
            <h2
              className="text-base font-bold leading-tight"
              style={{ color: 'var(--text-primary)' }}
            >
              {t.w09.title}
            </h2>
            <p className="text-[11px]" style={{ color: 'var(--text-secondary)' }}>
              {isTa ? 'நேரடி குரல் & 10 முகவர் உதவியாளர்' : 'Live Voice + 10 SHG Agents'}
            </p>
          </div>
        </div>
        <div className="flex items-center gap-1">
          {voiceSupported && isOnline && consented && (
            <button
              type="button"
              data-testid="w09-live-call-toggle"
              onClick={() => (liveCallActive ? endLiveVoiceCall() : startLiveVoiceCall())}
              className="inline-flex items-center gap-1 rounded-full px-2.5 py-1 text-[11px] font-bold text-white transition-colors"
              style={{
                backgroundColor: liveCallActive ? 'var(--coral-500)' : 'var(--primary-700)',
              }}
            >
              {liveCallActive ? (
                <>
                  <PhoneOff className="h-3.5 w-3.5" aria-hidden="true" />
                  <span>{isTa ? 'முடி' : 'End Call'}</span>
                </>
              ) : (
                <>
                  <PhoneCall className="h-3.5 w-3.5" aria-hidden="true" />
                  <span>{isTa ? 'குரல் அழைப்பு' : 'Voice Call'}</span>
                </>
              )}
            </button>
          )}
          <button
            type="button"
            data-testid="w09-autospeak-toggle"
            onClick={() => {
              const next = !autoSpeak;
              setAutoSpeak(next);
              if (!next) {
                stopSpeaking();
                setSpeakingMsgId(null);
              }
            }}
            aria-pressed={autoSpeak}
            aria-label={autoSpeak ? 'Mute voice replies' : 'Enable voice replies'}
            className="rounded-lg p-1.5 hover:bg-black/5"
            style={{ color: autoSpeak ? 'var(--primary-700)' : 'var(--text-secondary)' }}
          >
            {autoSpeak ? <Volume2 className="h-4 w-4" /> : <VolumeX className="h-4 w-4" />}
          </button>
          {onClose && (
            <button
              type="button"
              onClick={() => {
                endLiveVoiceCall();
                onClose();
              }}
              aria-label="Close AI Coordinator"
              className="rounded-lg p-1 hover:bg-black/5"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
      </div>

      {liveCallActive && (
        <div
          data-testid="w09-live-voice-stage"
          className="border-b px-4 py-3 text-white"
          style={{
            background: 'linear-gradient(135deg, #0E4D3B 0%, #0F6E55 60%, #1B8767 100%)',
            borderColor: 'var(--border)',
          }}
        >
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-2">
              <span className="inline-block h-2.5 w-2.5 animate-pulse rounded-full bg-[#9CE0BE]" />
              <span className="text-xs font-bold">
                {voiceState === 'listening'
                  ? isTa
                    ? `கேட்கிறது (${listenSeconds}s) — இயல்பாகப் பேசுங்கள்`
                    : `Listening (${listenSeconds}s) — speak naturally, pauses auto-send`
                  : voiceState === 'transcribing'
                    ? isTa
                      ? 'குரலை உரையாக மாற்றுகிறது...'
                      : 'Understanding your voice...'
                    : sending
                      ? isTa
                        ? 'முகவர்கள் செயல்படுகின்றன...'
                        : 'Kuralvi agents working...'
                      : speakingMsgId
                        ? isTa
                          ? 'குரல்வி பேசுகிறது...'
                          : 'Kuralvi is speaking...'
                        : isTa
                          ? 'குரல் உரையாடல் தயார்'
                          : 'Live Voice Call connected'}
              </span>
            </div>
          </div>

          <div className="mt-2.5 flex items-center justify-between gap-3">
            <div className="flex h-8 flex-1 items-center gap-1" aria-hidden="true">
              {WAVE_BAR_WEIGHTS.map((weight, idx) => {
                const activeEnergy =
                  voiceState === 'listening'
                    ? Math.max(0.18, micLevel * weight)
                    : speakingMsgId
                      ? 0.35 + ((idx % 3) * 0.2)
                      : 0.16;
                return (
                  <span
                    key={idx}
                    className="w-1.5 rounded-full bg-[#9CE0BE] transition-all duration-150"
                    style={{ height: `${Math.round(activeEnergy * 28)}px` }}
                  />
                );
              })}
            </div>

            <div className="flex items-center gap-1.5">
              {voiceState === 'listening' ? (
                <button
                  type="button"
                  onClick={() => void handleMicToggle()}
                  className="rounded-full bg-white px-3 py-1 text-[11px] font-bold text-[#0F6E55]"
                >
                  {isTa ? 'இப்போது அனுப்பு' : 'Send now'}
                </button>
              ) : speakingMsgId ? (
                <button
                  type="button"
                  onClick={handleInterruptAndSpeak}
                  className="rounded-full bg-white/20 px-3 py-1 text-[11px] font-bold text-white hover:bg-white/30"
                >
                  {isTa ? 'இடைமறித்து பேசு' : 'Interrupt & Speak'}
                </button>
              ) : !sending && voiceState === 'idle' ? (
                <button
                  type="button"
                  onClick={() => void startListeningTurn(true)}
                  className="rounded-full bg-white px-3 py-1 text-[11px] font-bold text-[#0F6E55]"
                >
                  {isTa ? 'பேசு' : 'Speak'}
                </button>
              ) : null}
            </div>
          </div>
        </div>
      )}

      {(!isOnline || !consented) && (
        <div
          data-testid="w09-disabled-banner"
          className="mx-3 mt-3 rounded-xl px-3 py-2.5 text-xs font-semibold"
          style={{
            backgroundColor: 'var(--warning-100)',
            color: 'var(--warning-500)',
          }}
        >
          {!isOnline ? t.w09.disabledOffline : t.w09.disabledConsent}
        </div>
      )}

      <div className="flex flex-wrap gap-1.5 border-b p-3" style={{ borderColor: 'var(--border)' }}>
        {QUICK_CHIPS.map((chip) => (
          <button
            key={chip}
            type="button"
            disabled={!canQueryAi}
            onClick={() => void sendPrompt(chip)}
            className="rounded-full border px-3 py-1.5 text-left text-xs font-medium transition-colors hover:bg-[#EEF7F2] disabled:opacity-45"
            style={{
              borderColor: 'var(--border)',
              color: 'var(--text-primary)',
            }}
          >
            {chip}
          </button>
        ))}
      </div>

      <div className="flex-1 space-y-3 overflow-y-auto p-3">
        {chatMessages.length === 0 && (
          <div
            className="rounded-xl border border-dashed p-4 text-center text-xs"
            style={{
              borderColor: 'var(--border)',
              color: 'var(--text-secondary)',
            }}
          >
            <p className="font-semibold" style={{ color: 'var(--text-primary)' }}>
              {isTa
                ? '“குரல் அழைப்பு” தட்டி நேரடியாகப் பேசுங்கள்'
                : 'Tap “Voice Call” for a natural hands-free conversation'}
            </p>
            <p className="mt-1">
              {isTa
                ? 'பணி பதிவு, புதிய ஆர்டர், மறுபகிர்வு, சரக்கு, ஒப்புதல், ஊதியம் & அறிக்கை அனைத்தையும் குரலால் செய்யலாம்.'
                : 'Talk naturally to log batch progress, create & cost orders, rescue deadlines, restock inventory, chase quorum, or export reports.'}
            </p>
          </div>
        )}
        {chatMessages.map((m) => {
          const dt = new Date(m.timestampMs);
          const hhmm = `${String(dt.getHours()).padStart(2, '0')}:${String(dt.getMinutes()).padStart(2, '0')}`;
          const body = isTa ? m.textTa : m.textEn;
          const plan = m.suggestPlan;
          const wf = m.workflowResult;
          const planKind =
            wf?.proposal_kind ??
            (plan && typeof plan.kind === 'string'
              ? plan.kind
              : plan && Array.isArray(plan.moves)
                ? 'reassignment'
                : 'reassignment');
          const moves: ReassignmentMove[] =
            plan && Array.isArray(plan.moves) ? (plan.moves as ReassignmentMove[]) : [];
          const batchEntries =
            plan && Array.isArray(plan.entries)
              ? (plan.entries as Array<{ member_id: string; name: string; units: number }>)
              : [];
          const annObj =
            plan && plan.announcement && typeof plan.announcement === 'object'
              ? (plan.announcement as { text_ta?: string; text_en?: string })
              : null;
          const annTa = annObj?.text_ta ?? (plan && typeof plan.text_ta === 'string' ? plan.text_ta : '');
          const annEn = annObj?.text_en ?? (plan && typeof plan.text_en === 'string' ? plan.text_en : '');
          const csvText = plan && typeof plan.csv === 'string' ? plan.csv : null;
          const csvFilename =
            plan && typeof plan.filename === 'string' ? plan.filename : 'kuralvi_report.csv';
          const isSpeakingThis = speakingMsgId === m.id;

          return (
            <div
              key={m.id}
              className="rounded-2xl border p-3 text-sm"
              style={{
                backgroundColor: m.isUser ? 'var(--primary-50)' : 'var(--bg)',
                borderColor: 'var(--border)',
              }}
            >
              {!m.isUser && m.toolsUsed && m.toolsUsed.length > 0 && (
                <div className="mb-2 flex flex-wrap gap-1">
                  {m.toolsUsed.map((toolName) => (
                    <span
                      key={toolName}
                      className="inline-flex items-center gap-1 rounded-full bg-white px-2 py-0.5 text-[10px] font-semibold"
                      style={{
                        color: 'var(--primary-700)',
                        border: '1px solid var(--primary-200)',
                      }}
                    >
                      <Wrench className="h-2.5 w-2.5" aria-hidden="true" />
                      {formatToolLabel(toolName, isTa)}
                    </span>
                  ))}
                </div>
              )}

              <p className="whitespace-pre-wrap" style={{ color: 'var(--text-primary)' }}>
                {body}
              </p>

              <div className="mt-1.5 flex items-center justify-between gap-2">
                <div className="text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                  {m.citations.length > 0
                    ? `Data cited: ${m.citations.join(', ')} · ${hhmm}`
                    : hhmm}
                </div>
                {!m.isUser && (
                  <button
                    type="button"
                    onClick={() => playMessageVoice(m.id, body)}
                    aria-label={isSpeakingThis ? 'Stop speaking' : 'Speak reply'}
                    className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold transition-colors hover:bg-black/5"
                    style={{ color: 'var(--primary-700)' }}
                  >
                    {isSpeakingThis ? (
                      <>
                        <Square className="h-3 w-3 fill-current" aria-hidden="true" />
                        <span>{isTa ? 'நிறுத்து' : 'Stop'}</span>
                      </>
                    ) : (
                      <>
                        <Volume2 className="h-3 w-3" aria-hidden="true" />
                        <span>{isTa ? 'கேள்' : 'Listen'}</span>
                      </>
                    )}
                  </button>
                )}
              </div>

              {(plan || wf) && (
                <div
                  className="mt-2.5 rounded-xl border bg-white p-3"
                  style={{ borderColor: 'var(--primary-200)' }}
                >
                  <div className="flex items-center justify-between gap-2">
                    <div
                      className="flex items-center gap-1.5 text-xs font-bold"
                      style={{ color: 'var(--primary-700)' }}
                    >
                      {planKind === 'announcement' ? (
                        <Megaphone className="h-3.5 w-3.5" aria-hidden="true" />
                      ) : (
                        <Sparkles className="h-3.5 w-3.5" aria-hidden="true" />
                      )}
                      <span>
                        {wf
                          ? isTa
                            ? wf.title_ta
                            : wf.title_en
                          : planKind === 'announcement'
                            ? isTa
                              ? 'குழு அறிவிப்பு பரிந்துரை'
                              : 'Proposed Group Announcement'
                            : `Proposal ${m.proposalId ?? ''}`.trim()}
                      </span>
                    </div>
                    {m.proposalDecision && (
                      <span
                        className="rounded-full px-2 py-0.5 text-[10px] font-bold uppercase"
                        style={{
                          backgroundColor:
                            m.proposalDecision === 'approved'
                              ? 'var(--success-100)'
                              : 'var(--bg)',
                          color:
                            m.proposalDecision === 'approved'
                              ? 'var(--success-500)'
                              : 'var(--text-secondary)',
                        }}
                      >
                        {m.proposalDecision === 'approved'
                          ? isTa
                            ? 'செயல்படுத்தப்பட்டது'
                            : 'Applied'
                          : isTa
                            ? 'நிராகரிக்கப்பட்டது'
                            : 'Dismissed'}
                      </span>
                    )}
                  </div>

                  {wf && wf.steps.length > 0 && (
                    <ul className="mt-2 space-y-1 text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                      {wf.steps.map((st, idx) => (
                        <li key={idx} className="flex items-start gap-1.5">
                          <CheckCircle2 className="mt-0.5 h-3 w-3 shrink-0 text-[#0F6E55]" />
                          <span>
                            <strong className="text-[#182822]">{st.agent}:</strong>{' '}
                            {isTa ? st.label_ta : st.label_en}
                          </span>
                        </li>
                      ))}
                    </ul>
                  )}

                  {batchEntries.length > 0 && (
                    <ul className="mt-2 space-y-1 text-xs">
                      {batchEntries.map((be) => (
                        <li
                          key={be.member_id}
                          className="flex items-center justify-between rounded-lg px-2 py-1"
                          style={{ backgroundColor: 'var(--bg)' }}
                        >
                          <span>{be.name}</span>
                          <span className="font-bold text-[#0F6E55]">+{be.units} units</span>
                        </li>
                      ))}
                    </ul>
                  )}

                  {moves.length > 0 && (
                    <ul className="mt-2 space-y-1 text-xs" style={{ color: 'var(--text-primary)' }}>
                      {moves.map((mv, i) => (
                        <li
                          key={`${mv.from_member_id ?? 'f'}_${mv.to_member_id ?? 't'}_${i}`}
                          className="flex items-center justify-between rounded-lg px-2 py-1"
                          style={{ backgroundColor: 'var(--bg)' }}
                        >
                          <span>
                            {mv.from_name ?? mv.from_member_id} → {mv.to_name ?? mv.to_member_id}
                          </span>
                          <span className="font-bold" style={{ color: 'var(--primary-700)' }}>
                            {mv.units ?? 0} {isTa ? 'யூனிட்' : 'units'}
                          </span>
                        </li>
                      ))}
                    </ul>
                  )}

                  {(annTa || annEn) && (
                    <div
                      className="mt-2 space-y-1 rounded-lg p-2 text-xs"
                      style={{
                        backgroundColor: 'var(--bg)',
                        color: 'var(--text-primary)',
                      }}
                    >
                      {annEn && <p>{annEn}</p>}
                      {annTa && annTa !== annEn && (
                        <p style={{ color: 'var(--text-secondary)' }}>{annTa}</p>
                      )}
                    </div>
                  )}

                  {csvText && (
                    <button
                      type="button"
                      onClick={() => handleDownloadCsv(csvText, csvFilename)}
                      className="mt-2 inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-xs font-semibold hover:bg-black/5"
                      style={{ borderColor: 'var(--border)', color: 'var(--primary-700)' }}
                    >
                      <Download className="h-3.5 w-3.5" aria-hidden="true" />
                      <span>Download CSV Report</span>
                    </button>
                  )}

                  {m.proposalId && !m.proposalDecision && (
                    <div className="mt-2.5 flex items-center gap-2">
                      <button
                        type="button"
                        data-testid={`w09-approve-btn-${m.id}`}
                        disabled={decidingId === m.proposalId}
                        onClick={() =>
                          void handleProposalDecision(
                            m.id,
                            m.proposalId!,
                            'approved',
                            planKind,
                          )
                        }
                        className="flex flex-1 items-center justify-center gap-1.5 rounded-full px-3 py-1.5 text-xs font-semibold text-white transition-opacity hover:opacity-90 disabled:opacity-60"
                        style={{ backgroundColor: 'var(--primary-600)' }}
                      >
                        <Check className="h-3.5 w-3.5" aria-hidden="true" />
                        <span>
                          {decidingId === m.proposalId
                            ? isTa
                              ? 'செயல்படுத்துகிறது...'
                              : 'Applying...'
                            : wf
                              ? isTa
                                ? wf.action_label_ta
                                : wf.action_label_en
                              : planKind === 'announcement'
                                ? isTa
                                  ? 'ஏற்று அனுப்பு'
                                  : 'Approve & Broadcast'
                                : isTa
                                  ? 'ஏற்று செயல்படுத்து'
                                  : 'Approve & Apply'}
                        </span>
                      </button>
                      <button
                        type="button"
                        data-testid={`w09-dismiss-btn-${m.id}`}
                        disabled={decidingId === m.proposalId}
                        onClick={() =>
                          void handleProposalDecision(
                            m.id,
                            m.proposalId!,
                            'dismissed',
                            planKind,
                          )
                        }
                        className="rounded-full border px-3 py-1.5 text-xs font-semibold transition-colors hover:bg-black/5 disabled:opacity-60"
                        style={{
                          borderColor: 'var(--border)',
                          color: 'var(--text-secondary)',
                        }}
                      >
                        {isTa ? 'வேண்டாம்' : 'Dismiss'}
                      </button>
                    </div>
                  )}

                  {planKind === 'reassignment' && !m.proposalDecision && (
                    <button
                      type="button"
                      data-testid={`w09-send-phone-btn-${m.id}`}
                      disabled={m.sentToPhone}
                      onClick={() => markSentToPhone(m.id)}
                      className="mt-2 flex w-full items-center justify-center gap-1.5 rounded-full px-3 py-1.5 text-xs font-semibold transition-colors disabled:opacity-70"
                      style={{
                        backgroundColor: m.sentToPhone
                          ? 'var(--success-100)'
                          : 'var(--primary-100)',
                        color: m.sentToPhone
                          ? 'var(--success-500)'
                          : 'var(--primary-800)',
                      }}
                    >
                      <Smartphone className="h-3.5 w-3.5" aria-hidden="true" />
                      <span>
                        {m.sentToPhone ? t.w09.sentToPhone : t.w09.sendToPhone}
                      </span>
                    </button>
                  )}
                </div>
              )}
            </div>
          );
        })}

        {!liveCallActive && (sending || voiceState !== 'idle') && (
          <div
            className="flex items-center gap-2 rounded-xl border px-3 py-2 text-xs font-medium"
            style={{
              backgroundColor:
                voiceState === 'listening' ? '#FFF1EC' : 'var(--primary-50)',
              borderColor:
                voiceState === 'listening' ? 'var(--coral-500)' : 'var(--primary-200)',
              color:
                voiceState === 'listening' ? 'var(--coral-500)' : 'var(--primary-700)',
            }}
          >
            {voiceState === 'listening' ? (
              <>
                <span className="inline-block h-2.5 w-2.5 animate-pulse rounded-full bg-current" />
                <span>
                  {isTa
                    ? `கேட்கிறது... (${listenSeconds}s) — அனுப்ப மைக்கைத் தட்டவும்`
                    : `Listening... (${listenSeconds}s / 14s) — tap stop to send`}
                </span>
              </>
            ) : (
              <>
                <Loader2 className="h-3.5 w-3.5 animate-spin" aria-hidden="true" />
                <span>
                  {voiceState === 'transcribing'
                    ? isTa
                      ? 'குரலை உரையாக மாற்றுகிறது...'
                      : 'Transcribing your voice...'
                    : isTa
                      ? 'குழு தரவு & கருவிகளை ஆராய்கிறது...'
                      : 'Running agent tools & checking live group data...'}
                </span>
              </>
            )}
          </div>
        )}
        <div ref={messagesEndRef} />
      </div>

      {errorText && (
        <div
          className="px-3 pb-1 text-xs font-medium"
          style={{ color: 'var(--danger-500)' }}
        >
          {errorText}
        </div>
      )}

      <form
        onSubmit={handleSubmit}
        className="flex items-center gap-2 border-t p-3"
        style={{ borderColor: 'var(--border)' }}
      >
        <button
          type="button"
          data-testid="w09-mic-btn"
          disabled={!isOnline || !consented || sending || voiceState === 'transcribing' || !voiceSupported}
          onClick={() => void handleMicToggle()}
          aria-label={voiceState === 'listening' ? 'Stop listening and send' : 'Speak to AI Coordinator'}
          title={
            voiceState === 'listening'
              ? 'Stop & send voice message'
              : 'Talk to Kuralvi Voice AI'
          }
          className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-xl text-white transition-transform active:scale-95 disabled:opacity-45"
          style={{
            backgroundColor:
              voiceState === 'listening' ? 'var(--coral-500)' : 'var(--primary-700)',
          }}
        >
          {voiceState === 'listening' ? (
            <Square className="h-4 w-4 fill-current" aria-hidden="true" />
          ) : (
            <Mic className="h-4 w-4" aria-hidden="true" />
          )}
        </button>

        <input
          data-testid="w09-input-field"
          value={input}
          disabled={!canQueryAi}
          onChange={(e) => setInput(e.target.value)}
          placeholder={t.w09.askPlaceholder}
          className="h-10 flex-1 rounded-xl border bg-white px-3 text-sm outline-none focus:border-[#2E8A63] disabled:bg-black/5"
          style={{ borderColor: 'var(--border)' }}
        />

        <button
          type="submit"
          data-testid="w09-send-btn"
          disabled={!canQueryAi || !input.trim()}
          aria-label="Send message"
          className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-xl text-white disabled:opacity-45"
          style={{ backgroundColor: 'var(--primary-500)' }}
        >
          <Send className="h-4 w-4" aria-hidden="true" />
        </button>
      </form>

      {footer && (
        <div
          data-testid="w09-provider-footer"
          className="px-3 pb-3 text-[11px] font-medium"
          style={{ color: 'var(--text-secondary)' }}
        >
          {footer}
        </div>
      )}
    </aside>
  );
}
