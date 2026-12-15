import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kuralvi_mobile/core/models/model_registry.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

final class SttResult {
  const SttResult({
    required this.transcript,
    required this.confidence,
    required this.engineName,
    this.errorMessage,
    this.commandText,
  });

  final String transcript;
  final double confidence;
  final String engineName;
  final String? errorMessage;

  /// Tamil or English wording for the command rules, when it differs from
  /// [transcript]. Empty when the words must not be read as a command.
  final String? commandText;

  /// Text to run commands on. Show [transcript] to the person instead.
  String get textForCommands => commandText ?? transcript;

  bool get isValid => errorMessage == null && transcript.trim().isNotEmpty;
}

final class SttRouteOutcome {
  const SttRouteOutcome({
    required this.result,
    required this.attempts,
    required this.shouldOpenKeypad,
    required this.engineUsed,
  });

  final SttResult result;
  final int attempts;
  final bool shouldOpenKeypad;
  final String engineUsed;
}

/// Strategy contract for swappable offline, platform, and cloud STT engines
/// (`docs/03` §11).
abstract interface class SttEngine {
  String get name;

  Future<bool> isAvailable();

  Future<SttResult> transcribe(
    Uint8List pcm16Mono16k, {
    String locale = 'ta-IN',
  });

  Future<void> unload();
}

/// Local offline IndicConformer-ta int8 adapter backed by `sherpa_onnx` &
/// `ModelRegistry` (`docs/06` §2.1, `ADR-06`).
final class LocalSttEngine implements SttEngine {
  LocalSttEngine({
    required ModelRegistry registry,
    this.modelName = 'indicconformer-ta-int8',
  }) : _registry = registry;

  final ModelRegistry _registry;
  final String modelName;
  sherpa_onnx.OfflineRecognizer? _recognizer;
  bool _bindingsInitialized = false;

  @override
  String get name => 'local_indic_conformer';

  @override
  Future<bool> isAvailable() async {
    final modelPath = await _registry.resolveReadyModelPath(modelName);
    if (modelPath == null) return false;
    final dir = File(modelPath).parent;
    final tokensFile = File('${dir.path}/tokens.txt');
    return tokensFile.existsSync();
  }

  Future<sherpa_onnx.OfflineRecognizer?> _ensureLoaded() async {
    if (_recognizer != null) {
      _registry.touchUsage(ModelKind.stt);
      return _recognizer;
    }
    final modelPath = await _registry.resolveReadyModelPath(modelName);
    if (modelPath == null) return null;
    final tokensPath = '${File(modelPath).parent.path}/tokens.txt';
    if (!File(tokensPath).existsSync()) return null;

    if (!_bindingsInitialized) {
      sherpa_onnx.initBindings();
      _bindingsInitialized = true;
    }

    final config = sherpa_onnx.OfflineRecognizerConfig(
      model: sherpa_onnx.OfflineModelConfig(
        nemoCtc: sherpa_onnx.OfflineNemoEncDecCtcModelConfig(model: modelPath),
        tokens: tokensPath,
        numThreads: 2,
        debug: false,
      ),
    );
    _recognizer = sherpa_onnx.OfflineRecognizer(config);
    await _registry.markLoaded(
      name: modelName,
      kind: ModelKind.stt,
      onUnload: unload,
    );
    return _recognizer;
  }

  @override
  Future<SttResult> transcribe(
    Uint8List pcm16Mono16k, {
    String locale = 'ta-IN',
  }) async {
    try {
      final rec = await _ensureLoaded();
      if (rec == null) {
        return SttResult(
          transcript: '',
          confidence: 0,
          engineName: name,
          errorMessage: 'Local STT model pack ($modelName) is not installed.',
        );
      }

      final samples = _pcm16ToFloat32(pcm16Mono16k);
      final stream = rec.createStream();
      try {
        stream.acceptWaveform(samples: samples, sampleRate: 16000);
        rec.decode(stream);
        final out = rec.getResult(stream);
        final text = out.text.trim();
        return SttResult(
          transcript: text,
          confidence: text.isEmpty ? 0.0 : 0.85,
          engineName: name,
        );
      } finally {
        stream.free();
      }
    } on Object catch (err) {
      return SttResult(
        transcript: '',
        confidence: 0,
        engineName: name,
        errorMessage: 'Local STT failed: $err',
      );
    }
  }

  static Float32List _pcm16ToFloat32(Uint8List bytes) {
    final count = bytes.length ~/ 2;
    final view = ByteData.sublistView(bytes);
    final floats = Float32List(count);
    for (var i = 0; i < count; i += 1) {
      floats[i] = view.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return floats;
  }

  @override
  Future<void> unload() async {
    _recognizer?.free();
    _recognizer = null;
  }
}

/// Android platform offline `SpeechRecognizer` (`ta-IN`) engine (`ADR-21`).
/// Always detects runtime availability explicitly — never assumes offline pack.
final class PlatformSttEngine implements SttEngine {
  PlatformSttEngine({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('kuralvi/platform_stt');

  final MethodChannel _channel;

  @override
  String get name => 'platform_android_ta';

  @override
  Future<bool> isAvailable() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isAvailable');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<SttResult> listenWithAndroidRecognizer({
    String locale = 'ta-IN',
    bool preferOffline = true,
  }) async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'listenOnce',
        <String, Object?>{'locale': locale, 'preferOffline': preferOffline},
      );
      final transcript = (map?['transcript'] as String? ?? '').trim();
      final conf = (map?['confidence'] as num?)?.toDouble() ?? 0.0;
      return SttResult(
        transcript: transcript,
        confidence: conf,
        engineName: name,
        errorMessage: transcript.isEmpty ? 'Empty speech result' : null,
      );
    } on Object catch (err) {
      return SttResult(
        transcript: '',
        confidence: 0,
        engineName: name,
        errorMessage: 'Platform STT unavailable or failed: $err',
      );
    }
  }

  @override
  Future<SttResult> transcribe(
    Uint8List pcm16Mono16k, {
    String locale = 'ta-IN',
  }) => listenWithAndroidRecognizer(locale: locale);

  @override
  Future<void> unload() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on Object {
      // Safe no-op on non-Android hosts or tests.
    }
  }
}

/// Cloud STT proxy hook (server `/v1/speech/stt` Groq Whisper — wired in Phase 9).
/// Strictly gated on explicit `cloud_ai` consent and connectivity.
final class CloudSttEngine implements SttEngine {
  CloudSttEngine({
    Future<SttResult> Function(Uint8List pcm, String locale)? proxyCall,
  }) : _proxyCall = proxyCall;

  final Future<SttResult> Function(Uint8List pcm, String locale)? _proxyCall;

  @override
  String get name => 'cloud_groq_whisper';

  @override
  Future<bool> isAvailable() async => _proxyCall != null;

  @override
  Future<SttResult> transcribe(
    Uint8List pcm16Mono16k, {
    String locale = 'ta-IN',
  }) async {
    final call = _proxyCall;
    if (call == null) {
      return SttResult(
        transcript: '',
        confidence: 0,
        engineName: name,
        errorMessage: 'Cloud STT proxy not wired (scheduled Phase 9).',
      );
    }
    return call(pcm16Mono16k, locale);
  }

  @override
  Future<void> unload() async {}
}

/// Deterministic manual keypad fallback representation (`docs/17` §1).
final class ManualKeypadFallback {
  const ManualKeypadFallback({required this.reasonTa, required this.reasonEn});

  final String reasonTa;
  final String reasonEn;
}

/// Coordinates primary STT -> 1 retry -> consented cloud or keypad fallback.
final class SttRouter {
  SttRouter({
    required SttEngine primaryLocal,
    required SttEngine platformFallback,
    SttEngine? cloudFallback,
    this.tauStt = 0.70,
  }) : _primaryLocal = primaryLocal,
       _platformFallback = platformFallback,
       _cloudFallback = cloudFallback;

  final SttEngine _primaryLocal;
  final SttEngine _platformFallback;
  final SttEngine? _cloudFallback;
  final double tauStt;

  Future<SttRouteOutcome> transcribeWithRetry({
    required Uint8List pcm16Mono16k,
    required bool cloudAiConsented,
    required bool isOnline,
    String locale = 'ta-IN',
    bool preferCloud = false,
  }) async {
    final cloud = cloudAiConsented && isOnline ? _cloudFallback : null;
    final cloudFirst =
        preferCloud && cloud != null && await cloud.isAvailable();
    if (cloudFirst) {
      final cloudRes = await cloud.transcribe(pcm16Mono16k, locale: locale);
      if (cloudRes.isValid && cloudRes.confidence >= tauStt) {
        return SttRouteOutcome(
          result: cloudRes,
          attempts: 1,
          shouldOpenKeypad: false,
          engineUsed: cloudRes.engineName,
        );
      }
    }

    final engine = await _primaryLocal.isAvailable()
        ? _primaryLocal
        : (await _platformFallback.isAvailable()
              ? _platformFallback
              : _primaryLocal);

    var attempts = 0;
    late SttResult latest;
    // Initial attempt + 1 retry (`docs/17` §1: retry once, then keypad).
    for (var i = 0; i < 2; i += 1) {
      attempts += 1;
      latest = _withoutForeignCommands(
        await engine.transcribe(pcm16Mono16k, locale: locale),
        locale,
      );
      if (latest.isValid && latest.confidence >= tauStt) {
        return SttRouteOutcome(
          result: latest,
          attempts: attempts,
          shouldOpenKeypad: false,
          engineUsed: latest.engineName,
        );
      }
    }

    if (cloud != null && !cloudFirst) {
      if (await cloud.isAvailable()) {
        final cloudRes = await cloud.transcribe(pcm16Mono16k, locale: locale);
        if (cloudRes.isValid && cloudRes.confidence >= tauStt) {
          return SttRouteOutcome(
            result: cloudRes,
            attempts: attempts + 1,
            shouldOpenKeypad: false,
            engineUsed: cloudRes.engineName,
          );
        }
        latest = cloudRes;
      }
    }

    return SttRouteOutcome(
      result: latest,
      attempts: attempts,
      shouldOpenKeypad: true,
      engineUsed: latest.engineName,
    );
  }

  /// On-device engines do not translate. Hindi, Malayalam, Kannada and Telugu
  /// text stays readable, but the Tamil and English rules must not guess
  /// numbers from it.
  static SttResult _withoutForeignCommands(SttResult result, String locale) {
    if (VoiceLanguage.fromLocaleTag(locale).hasCommandRules) return result;
    return SttResult(
      transcript: result.transcript,
      confidence: result.confidence,
      engineName: result.engineName,
      errorMessage: result.errorMessage,
      commandText: '',
    );
  }
}
