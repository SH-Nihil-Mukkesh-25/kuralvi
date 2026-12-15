import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/voice/nlu/grammar.dart';
import 'package:kuralvi_mobile/core/voice/recorder/voice_recorder.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';
import 'package:kuralvi_mobile/widgets/leader_ui_chrome.dart';

/// Leader full-screen green Voice Order Intake screen (`/l/intake`).
class L02VoiceIntakeScreen extends ConsumerStatefulWidget {
  const L02VoiceIntakeScreen({super.key});

  static const String sampleTamilUtterance =
      'நமக்கு 500 பை ஆர்டர் வந்திருக்கு. 20 நாள்ல முடிக்கணும். '
      'ஒரு பைக்கு 70 ரூபாய்.';

  @override
  ConsumerState<L02VoiceIntakeScreen> createState() =>
      _L02VoiceIntakeScreenState();
}

class _L02VoiceIntakeScreenState extends ConsumerState<L02VoiceIntakeScreen> {
  final TextEditingController _typedCtrl = TextEditingController();
  final RulesNluGrammar _grammar = const RulesNluGrammar();

  VoiceOrbState _orbState = VoiceOrbState.idle;
  double _audioLevel = 0;
  String _transcript = '';
  String? _parseHint;
  bool _showTypedInput = false;

  VoiceRecorder? _recorder;
  StreamSubscription<double>? _levelSub;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(draftIntakeProvider).transcript;
    if (existing.isNotEmpty) {
      _transcript = existing;
      _typedCtrl.text = existing;
    }
  }

  @override
  void dispose() {
    unawaited(_levelSub?.cancel());
    final rec = _recorder;
    _recorder = null;
    if (rec != null) {
      unawaited(rec.dispose());
    }
    _typedCtrl.dispose();
    super.dispose();
  }

  bool get _isTamil => ref.read(localeProvider).languageCode == 'ta';

  bool get _isCloudMode {
    final hasCloud =
        ref.watch(cloudAiAvailableProvider) ||
        ref.watch(aiGatewayProvider) != null ||
        ref.watch(speechGatewayProvider) != null;
    return hasCloud &&
        ref.watch(onlineConnectivityProvider) &&
        !ref.watch(cloudAiBudgetExhaustedProvider) &&
        ref.watch(appSettingsProvider).cloudAiConsented;
  }

  String get _cloudLabel => ref.watch(speechGatewayProvider) == null
      ? 'Cloud (Groq)'
      : 'Cloud (Sarvam)';

  void _closeScreen() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/l/home');
    }
  }

  Future<void> _speakExample() async {
    ref.read(lastSpokenTextProvider.notifier).state =
        L02VoiceIntakeScreen.sampleTamilUtterance;
    final slow = ref.read(appSettingsProvider).slowSpeech;
    await ref
        .read(ttsEngineProvider)
        .speak(
          L02VoiceIntakeScreen.sampleTamilUtterance,
          speechRate: slow ? 0.35 : 0.5,
        );
  }

  Future<void> _handleOrbTap() async {
    if (_orbState == VoiceOrbState.processing) return;
    if (_orbState == VoiceOrbState.listening) {
      await _recorder?.stopByUser();
      return;
    }
    await _startListening();
  }

  Future<void> _startListening() async {
    setState(() {
      _orbState = VoiceOrbState.listening;
      _parseHint = null;
      _audioLevel = 0.25;
    });

    final recorder = ref.read(voiceRecorderFactoryProvider)();
    _recorder = recorder;
    await _levelSub?.cancel();
    _levelSub = recorder.levelStream.listen((level) {
      if (!mounted) return;
      setState(() => _audioLevel = level);
    });

    try {
      await recorder.startFromUserTap();
      final capture = await recorder.waitForStop();
      await _levelSub?.cancel();
      _levelSub = null;
      await recorder.dispose();
      _recorder = null;
      if (!mounted) return;

      setState(() {
        _orbState = VoiceOrbState.processing;
        _audioLevel = 0;
      });

      final outcome = await transcribeForUi(ref, capture.pcm16Mono16k);
      if (!mounted) return;

      final recognized = outcome.result.transcript.trim();
      setState(() {
        _transcript = recognized;
        _typedCtrl.text = recognized;
      });

      await _parseAndNavigate(
        recognized,
        commandText: outcome.result.textForCommands,
        fromCloud: outcome.engineUsed.contains('cloud'),
      );
    } on Object catch (_) {
      await _levelSub?.cancel();
      _levelSub = null;
      await _recorder?.dispose();
      _recorder = null;
      if (!mounted) return;
      setState(() {
        _orbState = VoiceOrbState.idle;
        _audioLevel = 0.0;
        _parseHint = _catchQuantityHint();
      });
    }
  }

  String _catchQuantityHint() => _isTamil
      ? 'எண்ணிக்கையைப் பிடிக்க முடியவில்லை. மீண்டும் சொல்லுங்கள்.'
      : "I couldn't catch the quantity. Please say it again.";

  /// [commandText] is the Tamil or English wording when another language was
  /// spoken. The order keeps the person's own words.
  Future<void> _parseAndNavigate(
    String rawTranscript, {
    String? commandText,
    bool fromCloud = false,
  }) async {
    final text = rawTranscript.trim();
    final command = (commandText ?? text).trim();
    if (mounted) {
      setState(() {
        _transcript = text;
        _typedCtrl.text = text;
        _orbState = VoiceOrbState.processing;
        _parseHint = null;
      });
    }

    if (command.isEmpty) {
      if (!mounted) return;
      setState(() {
        _orbState = VoiceOrbState.idle;
        _parseHint = _catchQuantityHint();
      });
      return;
    }

    var res = _grammar.parse(command);
    var usedCloud = fromCloud;
    final cloudHook = ref.read(cloudNluHookProvider);
    final online =
        ref.read(onlineConnectivityProvider) &&
        !ref.read(cloudAiBudgetExhaustedProvider);
    final consented = ref.read(appSettingsProvider).cloudAiConsented;

    if ((!res.isComplete || res.confidence < 0.8) &&
        cloudHook != null &&
        online &&
        consented) {
      final cloudRes = await cloudHook.extract(
        transcript: command,
        expectedIntentHint: 'create_order',
      );
      if (cloudRes != null && cloudRes.slots.isNotEmpty) {
        res = NluResult(
          intent: cloudRes.intent == VoiceIntent.unknown
              ? res.intent
              : cloudRes.intent,
          confidence: cloudRes.confidence,
          slots: <String, Object?>{...res.slots, ...cloudRes.slots},
          missingSlots: cloudRes.missingSlots,
          hasAmbiguity: res.hasAmbiguity,
          clarificationSlot: res.clarificationSlot,
          clarificationQuestionTa: res.clarificationQuestionTa,
          clarificationQuestionEn: res.clarificationQuestionEn,
        );
        usedCloud = true;
      }
    }
    if (!mounted) return;

    final slots = res.slots;
    final parsed = parseCodeMixedSlots(command);
    final source = usedCloud ? 'cloud' : 'voice';

    final rawProduct = slots['product'] as String?;
    final lower = command.toLowerCase();
    final product =
        (rawProduct == null || rawProduct == 'Cloth Bag' || rawProduct == 'பை')
        ? ((lower.contains('சணல்') ||
                  lower.contains('jute') ||
                  lower.contains('பை') ||
                  lower.contains('bag'))
              ? 'Jute Bags (Handicraft)'
              : 'Cloth Bag')
        : rawProduct;
    final qty = (slots['quantity'] as num?)?.toInt() ?? parsed.quantity;
    if (qty == null || qty < 1) {
      setState(() {
        _orbState = VoiceOrbState.idle;
        _parseHint = _catchQuantityHint();
      });
      return;
    }

    final days =
        (slots['deadline_days'] as num?)?.toInt() ?? parsed.deadlineDays ?? 20;
    final unitPaise =
        (slots['unit_price_paise'] as num?)?.toInt() ??
        (slots['price_paise'] as num?)?.toInt() ??
        (parsed.pricePerUnitRupees != null
            ? parsed.pricePerUnitRupees! * 100
            : null);
    final ambiguousRupees = (slots['ambiguous_rupees'] as num?)?.toInt();

    int? buyerPaise;
    int? memberRatePaise;
    final mentionsBuyer = lower.contains('buyer') || lower.contains('வாங்கு');
    final mentionsMember =
        lower.contains('member') ||
        lower.contains('கூலி') ||
        lower.contains('ஒரு பைக்கு');

    final resolvedPaise =
        unitPaise ?? (ambiguousRupees != null ? ambiguousRupees * 100 : null);
    if (resolvedPaise != null) {
      if (mentionsMember && !mentionsBuyer) {
        memberRatePaise = resolvedPaise;
      } else {
        buyerPaise = resolvedPaise;
      }
    }

    final lowFields = <String>{
      if (res.confidence < 0.72) 'quantity',
      if (res.confidence < 0.72) 'deadline_days',
    };
    final sources = <String, String>{
      'product': source,
      'quantity': source,
      'deadline_days': source,
      if (buyerPaise != null) 'buyer_price': source,
      if (memberRatePaise != null) 'member_rate': source,
    };

    ref.read(draftIntakeProvider.notifier).state = OrderIntakeDraft(
      product: product,
      quantity: qty,
      deadlineDays: days,
      buyerPricePaisePerUnit: buyerPaise,
      memberRatePaisePerUnit: memberRatePaise,
      transcript: text,
      ambiguousAmountPaise: res.hasAmbiguity ? resolvedPaise : null,
      fieldSources: sources,
      lowConfidenceFields: lowFields,
    );

    setState(() => _orbState = VoiceOrbState.idle);
    await context.push('/l/intake/confirm');
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final cloudOnline = _isCloudMode;

    final statusCaption = switch (_orbState) {
      VoiceOrbState.idle =>
        isTa ? 'தட்டி உங்கள் ஆர்டரைச் சொல்லுங்கள்' : 'Tap and speak your order',
      VoiceOrbState.listening => isTa ? 'கேட்கிறேன்…' : 'Listening…',
      VoiceOrbState.processing =>
        isTa
            ? 'உங்கள் ஆர்டரைப் புரிந்துகொள்கிறேன்…'
            : 'Understanding your order…',
    };

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(gradient: KuralviColors.headerGradient),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KuralviSpacing.s16,
                  KuralviSpacing.s8,
                  KuralviSpacing.s8,
                  KuralviSpacing.s8,
                ),
                child: Row(
                  children: [
                    const KuralviCollectiveMark(),
                    const SizedBox(width: KuralviSpacing.s12),
                    Expanded(
                      child: Text(
                        'SHG Assistant',
                        style: KuralviTypography.title.copyWith(
                          color: KuralviColors.onPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const Key('l02_close_btn'),
                      onPressed: _closeScreen,
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      constraints: const BoxConstraints(
                        minWidth: KuralviSpacing.minTouchTarget,
                        minHeight: KuralviSpacing.minTouchTarget,
                      ),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: KuralviColors.onPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    KuralviSpacing.screenPadding,
                    KuralviSpacing.s16,
                    KuralviSpacing.screenPadding,
                    KuralviSpacing.s24,
                  ),
                  children: [
                    const SizedBox(height: KuralviSpacing.s16),
                    Center(
                      child: VoiceOrb(
                        key: const Key('l02_voice_orb'),
                        size: 160,
                        onDarkSurface: true,
                        showLabel: false,
                        state: _orbState,
                        audioLevel: _audioLevel,
                        semanticLabel: statusCaption,
                        onPressed: () => unawaited(_handleOrbTap()),
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s16),
                    if (_orbState == VoiceOrbState.listening) ...[
                      WaveformBar(
                        key: const Key('l02_waveform_bar'),
                        isListening: true,
                        audioLevel: _audioLevel,
                        activeColor: KuralviColors.onPrimary,
                        inactiveColor: KuralviColors.onPrimaryMuted,
                      ),
                      const SizedBox(height: KuralviSpacing.s12),
                    ],
                    Text(
                      statusCaption,
                      textAlign: TextAlign.center,
                      style: KuralviTypography.subtitle.copyWith(
                        color: KuralviColors.onPrimary,
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s24),
                    if (_parseHint != null) ...[
                      Container(
                        key: const Key('l02_parse_hint_banner'),
                        padding: const EdgeInsets.all(KuralviSpacing.s12),
                        decoration: BoxDecoration(
                          color: KuralviColors.accentLight,
                          borderRadius: BorderRadius.circular(
                            KuralviSpacing.radiusCard,
                          ),
                          border: Border.all(
                            color: KuralviColors.accent,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              color: KuralviColors.warning500,
                            ),
                            const SizedBox(width: KuralviSpacing.s8),
                            Expanded(
                              child: Text(
                                _parseHint!,
                                style: KuralviTypography.body.copyWith(
                                  color: KuralviColors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: KuralviSpacing.s16),
                    ],
                    if (_orbState == VoiceOrbState.idle) ...[
                      Container(
                        key: const Key('l02_example_chip'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: KuralviSpacing.s12,
                          vertical: KuralviSpacing.s8,
                        ),
                        decoration: BoxDecoration(
                          color: KuralviColors.onPrimary.withValues(
                            alpha: 0.14,
                          ),
                          borderRadius: BorderRadius.circular(
                            KuralviSpacing.radiusCard,
                          ),
                          border: Border.all(
                            color: KuralviColors.onPrimary.withValues(
                              alpha: 0.22,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Example: '
                                '${L02VoiceIntakeScreen.sampleTamilUtterance}',
                                style: KuralviTypography.caption.copyWith(
                                  color: KuralviColors.onPrimary,
                                ),
                              ),
                            ),
                            ReadAloudButton(
                              key: const Key('l02_example_speak_btn'),
                              onPressed: () => unawaited(_speakExample()),
                              color: KuralviColors.onPrimary,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: KuralviSpacing.s12),
                    ],
                    TranscriptBubble(
                      onDarkSurface: true,
                      text: _transcript,
                      placeholder: isTa
                          ? 'உங்கள் பேச்சு இங்கே தோன்றும்…'
                          : 'Your speech will appear here…',
                    ),
                    const SizedBox(height: KuralviSpacing.s16),
                    if (_showTypedInput) ...[
                      Container(
                        padding: const EdgeInsets.all(KuralviSpacing.s12),
                        decoration: BoxDecoration(
                          color: KuralviColors.surface,
                          borderRadius: BorderRadius.circular(
                            KuralviSpacing.radiusCard,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              key: const Key('l02_transcript_field'),
                              controller: _typedCtrl,
                              maxLines: 3,
                              decoration: InputDecoration(
                                labelText: isTa
                                    ? 'ஆர்டர் விவரத்தைத் தட்டச்சு செய்யவும்'
                                    : 'Type your order',
                                hintText: '500 bags, 20 days, ₹70 per bag',
                              ),
                            ),
                            const SizedBox(height: KuralviSpacing.s12),
                            PrimaryButton(
                              key: const Key('l02_parse_btn'),
                              label: isTa ? 'புரிந்துகொள்' : 'Understand order',
                              icon: Icons.check_rounded,
                              onPressed: () =>
                                  unawaited(_parseAndNavigate(_typedCtrl.text)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: KuralviSpacing.s12),
                    ],
                    Center(
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: KuralviSpacing.s12,
                        runSpacing: KuralviSpacing.s4,
                        children: [
                          TextButton.icon(
                            key: const Key('l02_type_instead_btn'),
                            onPressed: () => setState(
                              () => _showTypedInput = !_showTypedInput,
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: KuralviColors.onPrimary,
                              minimumSize: const Size(
                                KuralviSpacing.minTouchTarget,
                                KuralviSpacing.minTouchTarget,
                              ),
                            ),
                            icon: const Icon(Icons.keyboard_outlined, size: 18),
                            label: Text(
                              isTa ? 'தட்டச்சு செய்ய' : 'Type instead',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s8),
                    Text(
                      cloudOnline ? _cloudLabel : 'On-device (offline)',
                      key: const Key('l02_stt_mode_status'),
                      textAlign: TextAlign.center,
                      style: KuralviTypography.caption.copyWith(
                        color: KuralviColors.onPrimary.withValues(alpha: 0.78),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
