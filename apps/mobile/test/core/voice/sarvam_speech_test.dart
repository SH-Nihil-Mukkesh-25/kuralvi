import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_mobile/core/voice/sarvam_speech.dart';
import 'package:kuralvi_mobile/core/voice/stt/stt_engine.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';

final class _FakeSpeech implements SpeechGateway {
  SpeechTranscriptDto transcript = const SpeechTranscriptDto(
    transcript: '२०० बैग',
    confidence: 0.9,
    provider: 'sarvam',
    commandText: '200 bags',
  );
  bool unavailable = false;
  final List<String> languages = [];
  final List<({String text, String source, String target, double pace})>
  spoken = [];

  void _check() {
    if (!unavailable) return;
    throw const ApiError(
      code: 'CLOUD_UNAVAILABLE',
      message: 'No key',
      messageTa: '',
      statusCode: 503,
    );
  }

  @override
  Future<SpeechTranscriptDto> transcribeSpeech({
    required Uint8List wavBytes,
    required String language,
    required String speakerId,
  }) async {
    _check();
    languages.add('$language/$speakerId');
    return transcript;
  }

  @override
  Future<SpeechAudioDto> synthesizeSpeech({
    required String text,
    required String sourceLanguage,
    required String language,
    required double pace,
    required String speakerId,
  }) async {
    _check();
    spoken.add((
      text: text,
      source: sourceLanguage,
      target: language,
      pace: pace,
    ));
    return SpeechAudioDto(
      audioBytes: Uint8List.fromList([1]),
      mimeType: 'audio/wav',
      spokenText: text,
      provider: 'sarvam',
    );
  }
}

final class _FakePlayer implements AudioClipPlayer {
  int played = 0;
  bool broken = false;

  @override
  Future<void> play(Uint8List bytes) async {
    if (broken) throw StateError('cannot decode');
    played += 1;
  }

  @override
  Future<void> stop() async {}
}

final class _FakeDeviceTts implements TtsEngine {
  final List<String> spoken = [];

  @override
  Future<void> speak(
    String text, {
    String locale = 'ta-IN',
    double speechRate = 0.45,
  }) async => spoken.add(text);

  @override
  Future<void> stop() async {}

  @override
  Future<void> playEarcon(VoiceEarcon earcon) async {}

  @override
  Future<TtsAvailability> checkTamilAvailability() async =>
      const TtsAvailability(hasTamilVoice: true, availableVoices: []);
}

final class _FakeStt implements SttEngine {
  _FakeStt(this.text);

  final String text;
  int calls = 0;

  @override
  String get name => 'fake_local';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<SttResult> transcribe(
    Uint8List pcm16Mono16k, {
    String locale = 'ta-IN',
  }) async {
    calls += 1;
    return SttResult(transcript: text, confidence: 0.9, engineName: name);
  }

  @override
  Future<void> unload() async {}
}

void main() {
  late _FakeSpeech speech;

  setUp(() => speech = _FakeSpeech());

  test('offers exactly the six requested languages', () {
    expect(VoiceLanguage.values.map((l) => l.code).toSet(), {
      'ta',
      'hi',
      'en',
      'ml',
      'kn',
      'te',
    });
    expect(VoiceLanguage.fromLocaleTag('kn-IN'), VoiceLanguage.kannada);
    expect(VoiceLanguage.tryFromCode('fr'), isNull);
  });

  group('listening', () {
    late _FakeStt phone;

    setUp(() => phone = _FakeStt('200 बैग'));

    Future<SttRouteOutcome> listen({
      String locale = 'hi-IN',
      bool consented = true,
      bool online = true,
    }) =>
        SttRouter(
          primaryLocal: phone,
          platformFallback: phone,
          cloudFallback: buildSarvamSttEngine(
            gateway: speech,
            speakerId: () => 'mem_meena',
          ),
        ).transcribeWithRetry(
          pcm16Mono16k: Uint8List(320),
          cloudAiConsented: consented,
          isOnline: online,
          locale: locale,
          preferCloud: true,
        );

    test('uses Sarvam first, in the chosen language', () async {
      final outcome = await listen();
      expect(outcome.engineUsed, 'cloud_sarvam');
      expect(outcome.result.transcript, '२०० बैग');
      expect(outcome.result.textForCommands, '200 bags');
      expect(speech.languages, ['hi/mem_meena']);
      expect(phone.calls, 0);
    });

    test('never sends audio without consent or internet', () async {
      await listen(consented: false);
      await listen(online: false);
      expect(speech.languages, isEmpty);
      expect(phone.calls, 2);
    });

    test('falls back to the phone, and takes no command from it in '
        'a language the rules cannot read', () async {
      speech.unavailable = true;
      final hindi = await listen();
      expect(hindi.engineUsed, 'fake_local');
      expect(hindi.result.transcript, '200 बैग');
      expect(hindi.result.textForCommands, isEmpty);
      final english = await listen(locale: 'en-IN');
      expect(english.result.textForCommands, '200 बैग');
    });

    test('runs no command when the server distrusts the numbers', () async {
      speech.transcript = const SpeechTranscriptDto(
        transcript: 'കുറച്ച് ബാഗ്',
        confidence: 0.9,
        provider: 'sarvam',
        commandText: null,
      );
      final outcome = await listen(locale: 'ml-IN');
      expect(outcome.result.textForCommands, isEmpty);
    });
  });

  group('speaking', () {
    late _FakePlayer player;
    late _FakeDeviceTts device;
    late bool allowed;
    late SarvamTtsEngine tts;

    setUp(() {
      player = _FakePlayer();
      device = _FakeDeviceTts();
      allowed = true;
      tts = SarvamTtsEngine(
        gateway: speech,
        device: device,
        player: player,
        context: () => CloudSpeechContext(
          isAllowed: allowed,
          language: VoiceLanguage.telugu,
          speakerId: 'mem_meena',
        ),
      );
    });

    test('speaks the chosen language and reuses the clip', () async {
      await tts.speak('வணக்கம்', speechRate: 0.35);
      await tts.speak('வணக்கம்', speechRate: 0.35);
      await tts.speak('Hello', locale: 'en-IN', speechRate: 0.5);
      expect(player.played, 3);
      expect(speech.spoken, hasLength(2));
      expect(speech.spoken.first.source, 'ta');
      expect(speech.spoken.first.target, 'te');
      expect(speech.spoken.first.pace, lessThan(speech.spoken.last.pace));
      expect(speech.spoken.last.source, 'en');
      expect(device.spoken, isEmpty);
    });

    test('the phone speaks when the cloud voice is not allowed', () async {
      allowed = false;
      await tts.speak('Hello');
      expect(speech.spoken, isEmpty);
      expect(device.spoken, ['Hello']);
    });

    test('the phone speaks when Sarvam or the player fails', () async {
      speech.unavailable = true;
      await tts.speak('One');
      speech.unavailable = false;
      player.broken = true;
      await tts.speak('Two');
      expect(device.spoken, ['One', 'Two']);
    });

    test('a newer text silences the one still loading', () async {
      final first = tts.speak('Old screen');
      final second = tts.speak('New screen');
      await Future.wait([first, second]);
      expect(player.played, 1);
      expect(speech.spoken.single.text, 'New screen');
    });
  });
}
