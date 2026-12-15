import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_mobile/core/voice/cloud_ai_adapters.dart';
import 'package:kuralvi_mobile/core/voice/stt/stt_engine.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';

/// Longest text the server speaks in one request.
const int _maxCloudSpeechChars = 900;
const int _maxCachedClips = 24;
const double _slowRateLimit = 0.4;
const double _slowPace = 0.75;
const double _normalPace = 1;

/// How long to wait for a cloud voice before the phone speaks instead.
const Duration _cloudVoiceTimeout = Duration(seconds: 8);

final RegExp _tamilScript = RegExp('[஀-௿]');

/// Plays one audio clip and completes when it ends or is stopped.
abstract interface class AudioClipPlayer {
  Future<void> play(Uint8List bytes);

  Future<void> stop();
}

final class PlatformAudioClipPlayer implements AudioClipPlayer {
  const PlatformAudioClipPlayer();

  static const MethodChannel _channel = MethodChannel('kuralvi/audio_player');

  @override
  Future<void> play(Uint8List bytes) =>
      _channel.invokeMethod<void>('play', <String, Object?>{'bytes': bytes});

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Headless test host: nothing can be playing.
    }
  }
}

/// What the cloud voice needs to know at the moment of speaking.
final class CloudSpeechContext {
  const CloudSpeechContext({
    required this.isAllowed,
    required this.language,
    required this.speakerId,
  });

  /// Online, and this person agreed to cloud voice.
  final bool isAllowed;
  final VoiceLanguage language;
  final String speakerId;
}

/// Speaks with Sarvam in the chosen language, and with the phone's own voice
/// whenever Sarvam is not allowed or not reachable.
final class SarvamTtsEngine implements TtsEngine {
  SarvamTtsEngine({
    required SpeechGateway gateway,
    required TtsEngine device,
    required CloudSpeechContext Function() context,
    AudioClipPlayer player = const PlatformAudioClipPlayer(),
  }) : _gateway = gateway,
       _device = device,
       _context = context,
       _player = player;

  final SpeechGateway _gateway;
  final TtsEngine _device;
  final CloudSpeechContext Function() _context;
  final AudioClipPlayer _player;

  final LinkedHashMap<String, Uint8List> _clips =
      LinkedHashMap<String, Uint8List>();

  /// Goes up on every speak and stop, so a late clip never talks over a new
  /// screen.
  int _turn = 0;

  @override
  Future<void> speak(
    String text, {
    String locale = 'ta-IN',
    double speechRate = 0.45,
  }) async {
    final turn = _turn += 1;
    await _stopAll();
    if (turn != _turn || text.trim().isEmpty) return;

    final context = _context();
    if (context.isAllowed && text.length <= _maxCloudSpeechChars) {
      try {
        final clip = await _clipFor(text, context, speechRate);
        if (turn != _turn) return;
        await _player.play(clip);
        return;
      } on Object {
        // No network, no Sarvam key, budget spent or a clip that will not
        // play: fall through, so the person still hears the text.
        if (turn != _turn) return;
      }
    }
    await _device.speak(text, locale: locale, speechRate: speechRate);
  }

  Future<Uint8List> _clipFor(
    String text,
    CloudSpeechContext context,
    double speechRate,
  ) async {
    final pace = speechRate < _slowRateLimit ? _slowPace : _normalPace;
    final key = '${context.language.code}|$pace|$text';
    final cached = _clips.remove(key);
    if (cached != null) return _clips[key] = cached;

    final audio = await _gateway
        .synthesizeSpeech(
          text: text,
          sourceLanguage: _tamilScript.hasMatch(text) ? 'ta' : 'en',
          language: context.language.code,
          pace: pace,
          speakerId: context.speakerId,
        )
        .timeout(_cloudVoiceTimeout);
    if (_clips.length >= _maxCachedClips) _clips.remove(_clips.keys.first);
    return _clips[key] = audio.audioBytes;
  }

  Future<void> _stopAll() async {
    await _player.stop();
    await _device.stop();
  }

  @override
  Future<void> stop() {
    _turn += 1;
    return _stopAll();
  }

  @override
  Future<TtsAvailability> checkTamilAvailability() =>
      _device.checkTamilAvailability();

  @override
  Future<void> playEarcon(VoiceEarcon earcon) => _device.playEarcon(earcon);
}

/// Builds the speech-to-text engine that uses Sarvam through the server.
CloudSttEngine buildSarvamSttEngine({
  required SpeechGateway gateway,
  required String Function() speakerId,
}) {
  const engineName = 'cloud_sarvam';
  return CloudSttEngine(
    proxyCall: (pcm16Mono16k, locale) async {
      final language = VoiceLanguage.fromLocaleTag(locale);
      try {
        final res = await gateway.transcribeSpeech(
          wavBytes: wrapPcm16Mono16kAsWav(pcm16Mono16k),
          language: language.code,
          speakerId: speakerId(),
        );
        return SttResult(
          transcript: res.transcript,
          confidence: res.confidence,
          engineName: engineName,
          commandText:
              res.commandText ??
              (language.hasCommandRules ? res.transcript : ''),
        );
      } on Object catch (err) {
        return SttResult(
          transcript: '',
          confidence: 0,
          engineName: engineName,
          errorMessage: err is ApiError ? err.message : '$err',
        );
      }
    },
  );
}
