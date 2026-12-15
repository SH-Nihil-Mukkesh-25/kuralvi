import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart' show Role;
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/voice/nlu/grammar.dart';
import 'package:kuralvi_mobile/core/voice/nlu/nlu_router.dart';
import 'package:kuralvi_mobile/core/voice/recorder/voice_recorder.dart';
import 'package:kuralvi_mobile/core/voice/stt/stt_engine.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Pure presentation widget for M05 Voice Capture fullscreen dim modal
/// (`docs/12` M05, `docs/15` §6).
class M05VoiceCaptureModal extends StatelessWidget {
  const M05VoiceCaptureModal({
    required this.intentHint,
    required this.isListening,
    required this.audioLevel,
    required this.partialTranscript,
    required this.onStopPressed,
    required this.onTypeInsteadPressed,
    this.onStartPressed,
    this.errorText,
    this.isOffline = false,
    this.onOfflineBannerTap,
    super.key,
  });

  static const Key levelMeterKey = Key('m05_level_meter');
  static const Key stopButtonKey = Key('m05_stop_button');
  static const Key typeInsteadButtonKey = Key('m05_type_instead_button');

  final String intentHint;
  final bool isListening;
  final double audioLevel;
  final String partialTranscript;
  final VoidCallback onStopPressed;
  final VoidCallback onTypeInsteadPressed;
  final VoidCallback? onStartPressed;
  final String? errorText;
  final bool isOffline;
  final VoidCallback? onOfflineBannerTap;

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    final isTamil = Localizations.localeOf(context).languageCode == 'ta';
    final example = intentHint == 'create_order'
        ? (isTamil
              ? 'எ.கா: "500 பை ஆர்டர், 20 நாள், பைக்கு 100 ரூபாய்"'
              : 'Try: "500 bags, 20 days, 100 rupees per bag"')
        : (isTamil
              ? 'எ.கா: "இன்று 30 பைகள் முடித்தேன்"'
              : 'Try: "Finished 30 bags today"');

    return ColoredBox(
      color: KuralviColors.overlay,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(KuralviSpacing.s24),
          child: Column(
            children: [
              if (isOffline) ...[
                OfflineBanner(onTap: onOfflineBannerTap),
                const SizedBox(height: KuralviSpacing.s12),
              ],
              SizedBox(
                width: double.infinity,
                child: Text(
                  l10n.micListening,
                  style: KuralviTypography.caption.copyWith(
                    color: KuralviColors.surface,
                  ),
                ),
              ),
              const Spacer(),
              VoiceOrb(
                state: isListening
                    ? VoiceOrbState.listening
                    : VoiceOrbState.idle,
                audioLevel: audioLevel,
                onPressed: isListening ? onStopPressed : onStartPressed,
              ),
              const SizedBox(height: KuralviSpacing.s20),
              WaveformBar(
                key: levelMeterKey,
                isListening: isListening,
                audioLevel: audioLevel,
              ),
              const SizedBox(height: KuralviSpacing.s16),
              Text(
                example,
                textAlign: TextAlign.center,
                style: KuralviTypography.body.copyWith(
                  color: KuralviColors.surface,
                ),
              ),
              if (partialTranscript.isNotEmpty) ...[
                const SizedBox(height: KuralviSpacing.s16),
                TranscriptBubble(text: partialTranscript),
              ],
              if (errorText != null) ...[
                const SizedBox(height: KuralviSpacing.s12),
                Text(
                  errorText!,
                  textAlign: TextAlign.center,
                  style: KuralviTypography.body.copyWith(
                    color: KuralviColors.warning500,
                  ),
                ),
              ],
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: KuralviSpacing.minTouchMember,
                child: FilledButton.icon(
                  key: stopButtonKey,
                  onPressed: isListening ? onStopPressed : onStartPressed,
                  icon: Icon(
                    isListening ? Icons.stop_rounded : Icons.mic_rounded,
                  ),
                  label: Text(
                    isListening
                        ? (isTamil ? 'நிறுத்து (Stop)' : 'Stop listening')
                        : l10n.micTapToSpeak,
                  ),
                ),
              ),
              const SizedBox(height: KuralviSpacing.s12),
              SizedBox(
                width: double.infinity,
                height: KuralviSpacing.minTouchMember,
                child: OutlinedButton.icon(
                  key: typeInsteadButtonKey,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: KuralviColors.surface,
                    side: const BorderSide(color: KuralviColors.surface),
                  ),
                  onPressed: onTypeInsteadPressed,
                  icon: const Icon(Icons.keyboard_alt_outlined),
                  label: Text(
                    isTamil
                        ? 'சிக்கலா? தட்டச்சு செய்யவும்'
                        : 'Having trouble? Type instead',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class M05VoiceCaptureScreen extends ConsumerStatefulWidget {
  const M05VoiceCaptureScreen({
    this.intentHint = 'general',
    this.sttRouter,
    this.ttsEngine,
    this.recorder,
    this.slmHook,
    this.cloudHook,
    this.cloudAiConsented = false,
    this.isOnline = false,
    super.key,
  });

  final String intentHint;
  final SttRouter? sttRouter;
  final TtsEngine? ttsEngine;
  final VoiceRecorder? recorder;
  final SlmExtractorHook? slmHook;
  final CloudNluHook? cloudHook;
  final bool cloudAiConsented;
  final bool isOnline;

  @override
  ConsumerState<M05VoiceCaptureScreen> createState() =>
      _M05VoiceCaptureScreenState();
}

class _M05VoiceCaptureScreenState extends ConsumerState<M05VoiceCaptureScreen> {
  late final VoiceRecorder _recorder =
      widget.recorder ?? VoiceRecorder(armWallClockTimers: true);
  late final bool _ownsRecorder = widget.recorder == null;
  late final TtsEngine _tts = widget.ttsEngine ?? ref.read(ttsEngineProvider);
  late final NluRouter _nlu = NluRouter(
    grammar: const RulesNluGrammar(),
    slmHook: widget.slmHook,
    cloudHook: widget.cloudHook ?? ref.read(cloudNluHookProvider),
  );
  final TextEditingController _typeController = TextEditingController();

  bool _isListening = false;
  bool _showKeypad = false;
  double _level = 0;
  String _transcript = '';
  NluRoutingResult? _routingResult;
  String? _errorText;
  StreamSubscription<double>? _levelSub;

  @override
  void initState() {
    super.initState();
    _levelSub = _recorder.levelStream.listen((lvl) {
      if (mounted) {
        setState(() => _level = lvl);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_levelSub?.cancel());
    if (_ownsRecorder) {
      unawaited(_recorder.dispose());
    }
    _typeController.dispose();
    super.dispose();
  }

  Future<void> _startCapture() async {
    final sw = Stopwatch()..start();
    setState(() {
      _errorText = null;
      _routingResult = null;
      _transcript = '';
    });
    try {
      await _recorder.startFromUserTap();
      await _tts.playEarcon(VoiceEarcon.start);
      if (mounted) {
        setState(() => _isListening = true);
      }
      final capture = await _recorder.waitForStop();
      await _tts.playEarcon(VoiceEarcon.stop);
      if (!mounted) return;
      setState(() => _isListening = false);

      final cloudStt = ref.read(cloudSttEngineProvider);
      final router =
          widget.sttRouter ??
          (cloudStt != null ? ref.read(sttRouterProvider) : null);
      if (capture.pcm16Mono16k.isEmpty || router == null) {
        setState(() => _showKeypad = true);
        return;
      }

      final budgetExhausted = ref.read(cloudAiBudgetExhaustedProvider);
      final settingsConsented = ref.read(appSettingsProvider).cloudAiConsented;
      final hasSpeechServer = ref.read(speechGatewayProvider) != null;
      final connected =
          widget.isOnline ||
          (hasSpeechServer && ref.read(onlineConnectivityProvider));
      final online = connected && !budgetExhausted;
      final consented = widget.cloudAiConsented || settingsConsented;

      final sttOutcome = await router.transcribeWithRetry(
        pcm16Mono16k: capture.pcm16Mono16k,
        cloudAiConsented: consented,
        isOnline: connected,
        locale: ref.read(voiceLanguageProvider).localeTag,
        preferCloud: hasSpeechServer,
      );
      if (!mounted) return;
      if (sttOutcome.shouldOpenKeypad || !sttOutcome.result.isValid) {
        await _tts.playEarcon(VoiceEarcon.error);
        if (!mounted) return;
        setState(() {
          _transcript = sttOutcome.result.transcript;
          _showKeypad = true;
        });
        return;
      }

      if (sttOutcome.result.textForCommands.trim().isEmpty) {
        // Heard, but the numbers could not be trusted in Tamil or English.
        setState(() {
          _transcript = sttOutcome.result.transcript;
          _showKeypad = true;
        });
        return;
      }

      final outcome = await _nlu.route(
        transcript: sttOutcome.result.textForCommands,
        sttConfidence: sttOutcome.result.confidence,
        sttEngine: sttOutcome.engineUsed,
        cloudAiConsented: consented,
        isOnline: online,
        elapsedMs: sw.elapsedMilliseconds,
        expectedIntentHint: widget.intentHint,
      );
      if (!mounted) return;
      if (_routeMemberQuestion(outcome)) return;
      setState(() {
        _transcript = sttOutcome.result.transcript;
        _routingResult = outcome;
        _showKeypad = false;
      });
    } on Object catch (err) {
      if (!mounted) return;
      setState(() {
        _isListening = false;
        _errorText = '$err';
      });
    }
  }

  Future<void> _stopCapture() async {
    await _recorder.stopByUser();
  }

  Future<void> _parseTypedTranscript(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final outcome = await _nlu.route(
      transcript: trimmed,
      sttConfidence: 1,
      sttEngine: 'manual_keypad',
      cloudAiConsented: false,
      isOnline: false,
      elapsedMs: 10,
      expectedIntentHint: widget.intentHint,
    );
    if (!mounted) return;
    if (_routeMemberQuestion(outcome)) return;
    setState(() {
      _transcript = trimmed;
      _routingResult = outcome;
      _showKeypad = false;
    });
  }

  /// Member questions ("how much have I earned?", "why is it less?", "how is
  /// my work?") go straight to the screen that answers them aloud. Returns
  /// true when it navigated. Leaders keep the confirm-card flow.
  bool _routeMemberQuestion(NluRoutingResult outcome) {
    final role = ref.read(activeProfileProvider).role;
    if (role == Role.leader || role == Role.operator) return false;
    final intent = outcome.result.intent;
    const questionIntents = {
      VoiceIntent.askEarnings,
      VoiceIntent.askWhy,
      VoiceIntent.askStatus,
    };
    if (!questionIntents.contains(intent)) return false;
    final route = memberVoiceRouteFor(intent);
    if (route == null) return false;
    context.go(route);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    final routing = _routingResult;
    final isTamil = Localizations.localeOf(context).languageCode == 'ta';
    final isDeviceOnline =
        widget.isOnline || ref.watch(onlineConnectivityProvider);

    if (routing != null) {
      final fields = routing.result.slots.entries
          .map(
            (e) => ConfirmField(
              label: e.key,
              value: '${e.value}',
              source: routing.sttEngine == 'manual_keypad'
                  ? FieldSource.typed
                  : FieldSource.voice,
              lowConfidence: routing.lowSttConfidence,
            ),
          )
          .toList(growable: false);

      return Scaffold(
        appBar: KuralviHeader(title: l10n.micTapToSpeak, showBack: true),
        body: Column(
          children: [
            if (!isDeviceOnline)
              OfflineBanner(onTap: () => context.push('/offline')),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(KuralviSpacing.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (routing.result.clarificationQuestionTa != null)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: KuralviSpacing.s12,
                        ),
                        child: Text(
                          isTamil
                              ? routing.result.clarificationQuestionTa!
                              : (routing.result.clarificationQuestionEn ?? ''),
                          style: KuralviTypography.body,
                        ),
                      ),
                    ConfirmCard(
                      transcript: _transcript,
                      fields: fields.isNotEmpty
                          ? fields
                          : <ConfirmField>[
                              ConfirmField(
                                label: 'intent',
                                value: routing.result.intent.name,
                              ),
                            ],
                      onShowAutoTts: () {
                        final summary = _buildReadbackTa(routing.result);
                        ref.read(lastSpokenTextProvider.notifier).state =
                            summary;
                        unawaited(_tts.speak(summary));
                      },
                      onConfirm: () async {
                        await _tts.playEarcon(VoiceEarcon.saved);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      onEdit: () => setState(() => _showKeypad = true),
                      onCancel: () => setState(() => _routingResult = null),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_showKeypad) {
      return Scaffold(
        appBar: KuralviHeader(title: l10n.m04TabType, showBack: true),
        body: Column(
          children: [
            if (!isDeviceOnline)
              OfflineBanner(onTap: () => context.push('/offline')),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(KuralviSpacing.s20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _typeController,
                      decoration: InputDecoration(
                        labelText: isTamil
                            ? 'விவரத்தைத் தட்டச்சு செய்க'
                            : 'Type command',
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s16),
                    SizedBox(
                      width: double.infinity,
                      height: KuralviSpacing.minTouchMember,
                      child: FilledButton(
                        onPressed: () =>
                            _parseTypedTranscript(_typeController.text),
                        child: Text(isTamil ? 'சரிபார்' : 'Parse'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: M05VoiceCaptureModal(
        intentHint: widget.intentHint,
        isListening: _isListening,
        audioLevel: _level,
        partialTranscript: _transcript,
        errorText: _errorText,
        isOffline: !isDeviceOnline,
        onOfflineBannerTap: () => context.push('/offline'),
        onStartPressed: _startCapture,
        onStopPressed: _stopCapture,
        onTypeInsteadPressed: () => setState(() => _showKeypad = true),
      ),
    );
  }

  String _buildReadbackTa(NluResult result) {
    if (result.clarificationQuestionTa != null) {
      return result.clarificationQuestionTa!;
    }
    if (result.intent == VoiceIntent.reportProgress) {
      final units = result.slots['units'] as int? ?? 0;
      return '$units பைகள் முடித்ததாகப் பதிவாகிறது. சரியா?';
    }
    if (result.intent == VoiceIntent.createOrder) {
      final quantity = result.slots['quantity'] as int? ?? 0;
      final days = result.slots['deadline_days'] as int? ?? 0;
      final rateRupees =
          result.slots['price_per_unit_rupees'] as int? ??
          result.slots['total_price_rupees'] as int? ??
          0;
      final spokenPrice = speakNumbers(rateRupees * 100);
      return '$quantity பைகள், $days நாட்கள், $spokenPrice. சரியா?';
    }
    return _transcript;
  }
}
