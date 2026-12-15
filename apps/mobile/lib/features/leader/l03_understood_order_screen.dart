import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/voice/recorder/voice_recorder.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';
import 'package:kuralvi_mobile/widgets/leader_ui_chrome.dart';

enum L03VoiceReplyAction { confirm, edit, unknown }

/// Parses short yes/no voice replies on [L03UnderstoodOrderScreen].
L03VoiceReplyAction parseL03VoiceReply(String transcript) {
  final lower = transcript.trim().toLowerCase();
  if (lower.isEmpty) return L03VoiceReplyAction.unknown;

  const confirmCues = <String>[
    'ஆமா',
    'ஆம்',
    'சரி',
    'yes',
    'confirm',
    'ok',
    'create',
  ];
  const editCues = <String>[
    'இல்ல',
    'இல்லை',
    'மாற்று',
    'திருத்து',
    'no',
    'edit',
    'change',
  ];

  for (final cue in editCues) {
    if (lower.contains(cue)) return L03VoiceReplyAction.edit;
  }
  for (final cue in confirmCues) {
    if (lower.contains(cue)) return L03VoiceReplyAction.confirm;
  }
  return L03VoiceReplyAction.unknown;
}

/// L03 — AI Understanding & Approval screen (`/l/intake/confirm`).
class L03UnderstoodOrderScreen extends ConsumerStatefulWidget {
  const L03UnderstoodOrderScreen({super.key});

  @override
  ConsumerState<L03UnderstoodOrderScreen> createState() =>
      _L03UnderstoodOrderScreenState();
}

class _L03UnderstoodOrderScreenState
    extends ConsumerState<L03UnderstoodOrderScreen> {
  static const List<String> _monthNames = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  late String _product;
  late int _quantity;
  late int _deadlineDays;
  late int _ratePerUnit;
  late int _buyerPricePerUnit;
  late String _buyerName;
  late Set<String> _lowConfidenceFields;
  late String _transcript;

  String? _editingField;
  final TextEditingController _inlineCtrl = TextEditingController();

  bool _isSubmitting = false;
  bool _isListeningReply = false;
  String? _voiceHint;
  VoiceRecorder? _recorder;
  bool _autoSpoken = false;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(draftIntakeProvider);
    _product = (draft.product.trim().isEmpty || draft.product == 'Cloth Bag')
        ? 'Jute Bags (Handicraft)'
        : draft.product;
    _quantity = draft.quantity ?? 500;
    _deadlineDays = draft.deadlineDays ?? 20;
    _ratePerUnit = (draft.memberRatePaisePerUnit ?? 7000) ~/ 100;
    _buyerPricePerUnit =
        (draft.buyerPricePaisePerUnit ?? (_ratePerUnit * 2) * 100) ~/ 100;
    _buyerName = draft.buyerName?.trim() ?? '';
    _lowConfidenceFields = Set<String>.from(draft.lowConfidenceFields);
    _transcript = draft.transcript.trim();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_autoSpoken) {
        _autoSpoken = true;
        unawaited(_speakSummary());
      }
    });
  }

  @override
  void dispose() {
    final rec = _recorder;
    _recorder = null;
    if (rec != null) {
      unawaited(rec.dispose());
    }
    _inlineCtrl.dispose();
    super.dispose();
  }

  bool get _isTamil => ref.read(localeProvider).languageCode == 'ta';

  String _formatDate(DateTime date) {
    final d = date.day;
    final m = _monthNames[date.month - 1];
    return '$d $m ${date.year}';
  }

  String _formatIndianNumber(int value) {
    final negative = value < 0;
    final digits = value.abs().toString();
    if (digits.length <= 3) return '${negative ? '-' : ''}$digits';
    final lastThree = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    return '${negative ? '-' : ''}${groups.join(',')},$lastThree';
  }

  String _tamilProductName(String product) {
    final lower = product.toLowerCase();
    if (lower.contains('jute') || lower.contains('bag')) return 'சணல் பை';
    if (lower.contains('basket')) return 'பனையோலை கூடை';
    if (lower.contains('mask')) return 'பருத்தி முகக்கவசம்';
    return product;
  }

  String _summarySpeechText(int memberCount) {
    final total = _formatIndianNumber(_quantity * _ratePerUnit);
    if (_isTamil) {
      return 'உங்கள் ஆர்டர்: $_quantity ${_tamilProductName(_product)}, '
          '$_deadlineDays நாட்கள், ஒரு பைக்கு ₹$_ratePerUnit. '
          'மொத்த கூலி ₹$total. '
          'இந்த ஆர்டரை உருவாக்கி $memberCount உறுப்பினர்களுக்கு '
          'வேலையைப் பரிந்துரைக்கவா?';
    }
    return 'I understood your order: $_quantity $_product, '
        'deadline $_deadlineDays days, rate ₹$_ratePerUnit per bag, '
        'total payout ₹$total. '
        'Shall I create this order and suggest work for $memberCount members?';
  }

  Future<void> _speakSummary() async {
    final memberCount = ref.read(membersProvider).valueOrNull?.length ?? 15;
    await speakUiSummary(ref, _summarySpeechText(memberCount));
  }

  void _syncDraftProvider() {
    ref.read(draftIntakeProvider.notifier).state = ref
        .read(draftIntakeProvider)
        .copyWith(
          product: _product,
          quantity: _quantity,
          deadlineDays: _deadlineDays,
          memberRatePaisePerUnit: _ratePerUnit * 100,
          buyerPricePaisePerUnit: _buyerPricePerUnit * 100,
          buyerName: _buyerName,
          lowConfidenceFields: _lowConfidenceFields,
        );
  }

  void _startInlineEdit(String fieldKey, String initialValue) {
    setState(() {
      _editingField = fieldKey;
      _inlineCtrl.text = initialValue;
    });
  }

  void _commitInlineEdit(String fieldKey) {
    final raw = _inlineCtrl.text.trim();
    setState(() {
      switch (fieldKey) {
        case 'product':
          if (raw.isNotEmpty) _product = raw;
          _lowConfidenceFields.remove('product');
        case 'quantity':
          final parsed = int.tryParse(raw);
          if (parsed != null && parsed > 0) _quantity = parsed;
          _lowConfidenceFields.remove('quantity');
        case 'deadline':
          final parsed = int.tryParse(raw);
          if (parsed != null && parsed > 0) _deadlineDays = parsed;
          _lowConfidenceFields.remove('deadline_days');
        case 'rate':
          final parsed = int.tryParse(raw);
          if (parsed != null && parsed > 0) {
            _ratePerUnit = parsed;
            if (_buyerPricePerUnit < _ratePerUnit) {
              _buyerPricePerUnit = _ratePerUnit * 2;
            }
          }
          _lowConfidenceFields
            ..remove('member_rate')
            ..remove('buyer_price');
        case 'buyer':
          _buyerName = raw;
          _lowConfidenceFields.remove('buyer');
      }
      _editingField = null;
    });
    _syncDraftProvider();
  }

  Future<void> _openEditDetailsSheet() async {
    final result = await showModalBottomSheet<_EditedDetails>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: KuralviColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(KuralviSpacing.radiusHeaderBottom),
        ),
      ),
      builder: (_) => _EditDetailsSheet(
        isTamil: _isTamil,
        product: _product,
        quantity: _quantity,
        deadlineDays: _deadlineDays,
        ratePerUnit: _ratePerUnit,
        buyerName: _buyerName,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.product.isNotEmpty) _product = result.product;
      final qty = result.quantity;
      if (qty != null && qty > 0) _quantity = qty;
      final days = result.deadlineDays;
      if (days != null && days > 0) _deadlineDays = days;
      final rate = result.ratePerUnit;
      if (rate != null && rate > 0) {
        _ratePerUnit = rate;
        if (_buyerPricePerUnit < _ratePerUnit) {
          _buyerPricePerUnit = _ratePerUnit * 2;
        }
      }
      _buyerName = result.buyerName;
      _lowConfidenceFields.clear();
      _editingField = null;
    });
    _syncDraftProvider();
  }

  Future<void> _confirmOrder() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      final repo = ref.read(kuralviRepositoryProvider);
      final now = ref.read(nowProvider)();
      final created = await repo.createOrder(
        Order(
          id: '',
          product: _product,
          productTa: _tamilProductName(_product),
          quantity: _quantity,
          unit: 'bags',
          ratePerUnit: _ratePerUnit,
          buyerName: _buyerName,
          buyerPricePerUnit: _buyerPricePerUnit,
          createdAt: now,
          deadline: now.add(Duration(days: _deadlineDays)),
          status: KuralviOrderStatus.active,
          allocations: const <Allocation>[],
          transcript: _transcript.isEmpty ? null : _transcript,
          createdVia: _transcript.isEmpty
              ? OrderSource.manual
              : OrderSource.voice,
        ),
      );
      final suggested = await repo.suggestAllocation(
        _quantity,
        _deadlineDays,
        product: _product,
      );
      final existingMap = ref.read(suggestedAllocationsByOrderProvider);
      ref.read(suggestedAllocationsByOrderProvider.notifier).state =
          <String, List<Allocation>>{...existingMap, created.id: suggested};
      if (!ref.read(onlineConnectivityProvider)) {
        ref.read(pendingSyncItemIdsProvider.notifier).state = {
          ...ref.read(pendingSyncItemIdsProvider),
          created.id,
        };
        ref.read(syncStateProvider.notifier).state = SyncVisualState.queued;
      }
      ref.read(dataRevisionProvider.notifier).state += 1;
      unawaited(speakUiSummary(ref, '${created.id} created'));
      if (!mounted) return;
      context.go('/l/orders/${created.id}?tab=allocation');
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _saveAsDraft() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      final repo = ref.read(kuralviRepositoryProvider);
      final now = ref.read(nowProvider)();
      final created = await repo.createOrder(
        Order(
          id: '',
          product: _product,
          productTa: _tamilProductName(_product),
          quantity: _quantity,
          unit: 'bags',
          ratePerUnit: _ratePerUnit,
          buyerName: _buyerName,
          buyerPricePerUnit: _buyerPricePerUnit,
          createdAt: now,
          deadline: now.add(Duration(days: _deadlineDays)),
          status: KuralviOrderStatus.draft,
          allocations: const <Allocation>[],
          transcript: _transcript.isEmpty ? null : _transcript,
          createdVia: _transcript.isEmpty
              ? OrderSource.manual
              : OrderSource.voice,
        ),
      );
      if (!ref.read(onlineConnectivityProvider)) {
        ref.read(pendingSyncItemIdsProvider.notifier).state = {
          ...ref.read(pendingSyncItemIdsProvider),
          created.id,
        };
        ref.read(syncStateProvider.notifier).state = SyncVisualState.queued;
      }
      ref.read(dataRevisionProvider.notifier).state += 1;
      unawaited(speakUiSummary(ref, '${created.id} saved as draft'));
      if (!mounted) return;
      context.go('/l/orders?tab=drafts');
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _handleVoiceReplyTap() async {
    if (_isSubmitting) return;
    if (_isListeningReply) {
      await _recorder?.stopByUser();
      return;
    }

    setState(() {
      _isListeningReply = true;
      _voiceHint = _isTamil
          ? 'கேட்கிறேன்… "ஆமா" அல்லது "இல்ல" சொல்லுங்கள்'
          : 'Listening… say "Yes" or "No"';
    });

    final recorder = ref.read(voiceRecorderFactoryProvider)();
    _recorder = recorder;
    try {
      await recorder.startFromUserTap();
      final capture = await recorder.waitForStop();
      await recorder.dispose();
      _recorder = null;
      if (!mounted) return;

      final outcome = await transcribeForUi(ref, capture.pcm16Mono16k);
      if (!mounted) return;

      setState(() => _isListeningReply = false);
      final action = parseL03VoiceReply(outcome.result.textForCommands);
      switch (action) {
        case L03VoiceReplyAction.confirm:
          await _confirmOrder();
        case L03VoiceReplyAction.edit:
          await _openEditDetailsSheet();
        case L03VoiceReplyAction.unknown:
          setState(() {
            _voiceHint = _isTamil
                ? '"ஆமா" (உறுதி) அல்லது "இல்ல" (திருத்து) என்று சொல்லுங்கள்.'
                : 'Please say "Yes" to confirm or "No" to edit.';
          });
      }
    } on Object catch (_) {
      await _recorder?.dispose();
      _recorder = null;
      if (!mounted) return;
      setState(() {
        _isListeningReply = false;
        _voiceHint = _isTamil
            ? 'குரல் கேட்க முடியவில்லை. கீழே உள்ள பொத்தான்களைத் தட்டவும்.'
            : 'Could not capture voice. Tap a button below.';
      });
    }
  }

  Widget _buildFieldRow({
    required String fieldKey,
    required String editButtonKey,
    required IconData icon,
    required Color tint,
    required String label,
    required String value,
    required String rawEditValue,
    String? caption,
    bool isLowConfidence = false,
    bool isNumeric = false,
    bool isMutedValue = false,
    bool tabularFigures = false,
    VoidCallback? onRowTap,
  }) {
    final isEditing = _editingField == fieldKey;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KuralviSpacing.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onRowTap,
            borderRadius: BorderRadius.circular(KuralviSpacing.radiusInput),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: tint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: KuralviColors.primary),
                ),
                const SizedBox(width: KuralviSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: KuralviSpacing.s8,
                        runSpacing: KuralviSpacing.s4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(label, style: KuralviTypography.caption),
                          if (isLowConfidence)
                            StatusPill(
                              key: Key('l03_check_$fieldKey'),
                              variant: StatusPillVariant.behind,
                              label: _isTamil
                                  ? 'சரிபார்க்கவும்'
                                  : 'Please check',
                            ),
                        ],
                      ),
                      const SizedBox(height: KuralviSpacing.s4),
                      Text(
                        value,
                        style: isMutedValue
                            ? KuralviTypography.body.copyWith(
                                color: KuralviColors.textSecondary,
                              )
                            : KuralviTypography.subtitle.copyWith(
                                fontWeight: FontWeight.w700,
                                fontFeatures: tabularFigures
                                    ? const <FontFeature>[
                                        FontFeature.tabularFigures(),
                                      ]
                                    : null,
                              ),
                      ),
                      if (caption != null) ...[
                        const SizedBox(height: KuralviSpacing.s4),
                        Text(
                          caption,
                          style: KuralviTypography.caption.copyWith(
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  key: Key(editButtonKey),
                  onPressed: () {
                    if (isEditing) {
                      setState(() => _editingField = null);
                    } else {
                      _startInlineEdit(fieldKey, rawEditValue);
                    }
                  },
                  tooltip: 'Edit $label',
                  constraints: const BoxConstraints(
                    minWidth: KuralviSpacing.minTouchTarget,
                    minHeight: KuralviSpacing.minTouchTarget,
                  ),
                  icon: Icon(
                    isEditing ? Icons.close_rounded : Icons.edit_outlined,
                    size: 20,
                    color: KuralviColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (isEditing) ...[
            const SizedBox(height: KuralviSpacing.s8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('l03_inline_field_$fieldKey'),
                    controller: _inlineCtrl,
                    autofocus: true,
                    keyboardType: isNumeric
                        ? TextInputType.number
                        : TextInputType.text,
                    onSubmitted: (_) => _commitInlineEdit(fieldKey),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: label,
                    ),
                  ),
                ),
                const SizedBox(width: KuralviSpacing.s8),
                IconButton(
                  key: Key('l03_inline_save_$fieldKey'),
                  onPressed: () => _commitInlineEdit(fieldKey),
                  tooltip: 'Save $label',
                  constraints: const BoxConstraints(
                    minWidth: KuralviSpacing.minTouchTarget,
                    minHeight: KuralviSpacing.minTouchTarget,
                  ),
                  icon: const Icon(
                    Icons.check_circle_rounded,
                    color: KuralviColors.primary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Closes the whole voice flow (confirm + intake) back to where it began.
  void _closeFlow() {
    final router = GoRouter.of(context);
    if (router.canPop()) router.pop();
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/l/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final memberCount = ref.watch(membersProvider).valueOrNull?.length ?? 15;
    final now = ref.read(nowProvider)();
    final deadlineDate = now.add(Duration(days: _deadlineDays));
    final totalPayout = _quantity * _ratePerUnit;
    final displayTranscript = _transcript.isNotEmpty
        ? _transcript
        : '$_quantity $_product, $_deadlineDays days, ₹$_ratePerUnit';

    return Scaffold(
      backgroundColor: KuralviColors.primary,
      appBar: KuralviHeader(
        title: 'SHG Assistant',
        titleWidget: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const KuralviCollectiveMark(size: 26),
            const SizedBox(width: KuralviSpacing.s8),
            Flexible(
              child: Text(
                'SHG Assistant',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KuralviTypography.title.copyWith(
                  color: KuralviColors.onPrimary,
                ),
              ),
            ),
          ],
        ),
        extraBottomPadding: 6,
        showBack: true,
        onBackPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/l/intake');
          }
        },
        extraActions: [
          ReadAloudButton(
            key: const Key('l03_header_speak_btn'),
            color: KuralviColors.onPrimary,
            onPressed: () => unawaited(_speakSummary()),
          ),
          IconButton(
            key: const Key('l03_close_btn'),
            onPressed: _closeFlow,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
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
      body: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Material(
          color: KuralviColors.surface,
          child: Column(
            children: [
              if (!ref.watch(onlineConnectivityProvider))
                OfflineBanner(onTap: () => context.push('/offline')),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(KuralviSpacing.screenPadding),
                  children: [
                    // 1. User transcript bubble (right-aligned, soft mint)
                    Align(
                      alignment: Alignment.centerRight,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 310),
                        child: Container(
                          key: const Key('l03_user_bubble'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: KuralviSpacing.s16,
                            vertical: KuralviSpacing.s12,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE2F5E8),
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(
                                KuralviSpacing.radiusCard,
                              ),
                              topRight: Radius.circular(
                                KuralviSpacing.radiusCard,
                              ),
                              bottomLeft: Radius.circular(
                                KuralviSpacing.radiusCard,
                              ),
                              bottomRight: Radius.circular(KuralviSpacing.s4),
                            ),
                            border: Border.all(color: const Color(0xFFCBEAD5)),
                          ),
                          child: Text(
                            '“$displayTranscript”',
                            style: KuralviTypography.body,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s12),

                    // 2. Assistant understanding card
                    SectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isTa
                                ? 'உங்கள் ஆர்டரைப் புரிந்துகொண்டேன்:'
                                : 'I understood your order:',
                            style: KuralviTypography.subtitle.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: KuralviSpacing.s8),
                          _buildFieldRow(
                            fieldKey: 'product',
                            editButtonKey: 'l03_edit_product',
                            icon: Icons.shopping_bag_outlined,
                            tint: KuralviColors.tintPeach,
                            label: isTa ? 'பொருள்' : 'Product',
                            value: _product,
                            rawEditValue: _product,
                            isLowConfidence: _lowConfidenceFields.contains(
                              'product',
                            ),
                          ),
                          const Divider(height: 1, color: KuralviColors.border),
                          _buildFieldRow(
                            fieldKey: 'quantity',
                            editButtonKey: 'l03_edit_quantity',
                            icon: Icons.layers_outlined,
                            tint: KuralviColors.tintMint,
                            label: isTa ? 'எண்ணிக்கை' : 'Quantity',
                            value: isTa
                                ? '$_quantity பைகள்'
                                : '$_quantity bags',
                            rawEditValue: '$_quantity',
                            isLowConfidence: _lowConfidenceFields.contains(
                              'quantity',
                            ),
                            isNumeric: true,
                            tabularFigures: true,
                          ),
                          const Divider(height: 1, color: KuralviColors.border),
                          _buildFieldRow(
                            fieldKey: 'deadline',
                            editButtonKey: 'l03_edit_deadline',
                            icon: Icons.calendar_today_outlined,
                            tint: KuralviColors.tintPeach,
                            label: isTa ? 'கடைசி நாள்' : 'Deadline',
                            value: isTa
                                ? '$_deadlineDays நாட்கள் (${_formatDate(deadlineDate)})'
                                : '$_deadlineDays days (${_formatDate(deadlineDate)})',
                            rawEditValue: '$_deadlineDays',
                            isLowConfidence: _lowConfidenceFields.contains(
                              'deadline_days',
                            ),
                            isNumeric: true,
                            tabularFigures: true,
                          ),
                          const Divider(height: 1, color: KuralviColors.border),
                          _buildFieldRow(
                            fieldKey: 'rate',
                            editButtonKey: 'l03_edit_rate',
                            icon: Icons.currency_rupee_rounded,
                            tint: KuralviColors.tintSand,
                            label: isTa ? 'ஒரு பை கூலி' : 'Rate per bag',
                            value: '₹$_ratePerUnit',
                            caption: isTa
                                ? 'மொத்த கூலி ₹${_formatIndianNumber(totalPayout)}'
                                : 'Total payout ₹${_formatIndianNumber(totalPayout)}',
                            rawEditValue: '$_ratePerUnit',
                            isLowConfidence:
                                _lowConfidenceFields.contains('member_rate') ||
                                _lowConfidenceFields.contains('buyer_price'),
                            isNumeric: true,
                            tabularFigures: true,
                          ),
                          const Divider(height: 1, color: KuralviColors.border),
                          _buildFieldRow(
                            fieldKey: 'buyer',
                            editButtonKey: 'l03_edit_buyer',
                            icon: Icons.storefront_outlined,
                            tint: KuralviColors.tintSky,
                            label: isTa
                                ? 'வாங்குபவர் (விருப்பம்)'
                                : 'Buyer (optional)',
                            value: _buyerName.isEmpty
                                ? (isTa
                                      ? 'சேர்க்க தட்டவும்'
                                      : 'Optional — tap to add')
                                : _buyerName,
                            rawEditValue: _buyerName,
                            isMutedValue: _buyerName.isEmpty,
                            isLowConfidence: _lowConfidenceFields.contains(
                              'buyer',
                            ),
                            onRowTap: () =>
                                _startInlineEdit('buyer', _buyerName),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s12),

                    // 3. Assistant question card (warm cream + speaker icon)
                    Container(
                      key: const Key('l03_question_card'),
                      padding: const EdgeInsets.all(KuralviSpacing.s16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF7EA),
                        borderRadius: BorderRadius.circular(
                          KuralviSpacing.radiusCard,
                        ),
                        border: Border.all(color: const Color(0xFFF2DFC0)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              isTa
                                  ? 'இந்த ஆர்டரை உருவாக்கி $memberCount உறுப்பினர்களுக்கு '
                                        'வேலையைப் பரிந்துரைக்கவா?'
                                  : 'Shall I create this order and suggest work for '
                                        '$memberCount members?',
                              style: KuralviTypography.subtitle,
                            ),
                          ),
                          const SizedBox(width: KuralviSpacing.s8),
                          ReadAloudButton(
                            key: const Key('l03_speak_summary_btn'),
                            color: KuralviColors.primary,
                            onPressed: () => unawaited(_speakSummary()),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s12),

                    // 4. Voice reply row
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KuralviSpacing.s12,
                        vertical: KuralviSpacing.s8,
                      ),
                      decoration: BoxDecoration(
                        color: KuralviColors.surface,
                        borderRadius: BorderRadius.circular(
                          KuralviSpacing.radiusCard,
                        ),
                        border: Border.all(color: KuralviColors.border),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: KuralviSpacing.minTouchTarget,
                            height: KuralviSpacing.minTouchTarget,
                            child: Material(
                              color: _isListeningReply
                                  ? KuralviColors.accent
                                  : KuralviColors.primaryLight,
                              shape: const CircleBorder(),
                              child: InkWell(
                                key: const Key('l03_voice_reply_btn'),
                                customBorder: const CircleBorder(),
                                onTap: () => unawaited(_handleVoiceReplyTap()),
                                child: Icon(
                                  _isListeningReply
                                      ? Icons.graphic_eq_rounded
                                      : Icons.mic_rounded,
                                  color: _isListeningReply
                                      ? KuralviColors.onPrimary
                                      : KuralviColors.primary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: KuralviSpacing.s12),
                          Expanded(
                            child: Text(
                              _voiceHint ??
                                  (isTa
                                      ? '"ஆமா" (உறுதி) அல்லது "இல்ல" (திருத்து) என்று பேசலாம்'
                                      : 'Say "Yes" (ஆமா) to confirm or "No" (இல்ல) to edit'),
                              style: KuralviTypography.caption,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s16),

                    // 5. Action buttons
                    PrimaryButton(
                      key: const Key('l03_confirm_btn'),
                      icon: Icons.check_rounded,
                      label: isTa
                          ? 'ஆம், உருவாக்கிப் பகிர்'
                          : 'Yes, create and assign',
                      isLoading: _isSubmitting,
                      onPressed: _isSubmitting
                          ? null
                          : () => unawaited(_confirmOrder()),
                    ),
                    const SizedBox(height: KuralviSpacing.s12),
                    SecondaryButton(
                      key: const Key('l03_edit_details_btn'),
                      icon: Icons.edit_outlined,
                      label: isTa ? 'விவரங்களைத் திருத்து' : 'Edit details',
                      onPressed: _isSubmitting
                          ? null
                          : () => unawaited(_openEditDetailsSheet()),
                    ),
                    const SizedBox(height: KuralviSpacing.s8),
                    Center(
                      child: TextButton(
                        key: const Key('l03_save_draft_btn'),
                        onPressed: _isSubmitting
                            ? null
                            : () => unawaited(_saveAsDraft()),
                        child: Text(
                          isTa ? 'வரைவாகச் சேமி' : 'Save as draft',
                          style: KuralviTypography.label.copyWith(
                            color: KuralviColors.primary,
                          ),
                        ),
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

final class _EditedDetails {
  const _EditedDetails({
    required this.product,
    required this.quantity,
    required this.deadlineDays,
    required this.ratePerUnit,
    required this.buyerName,
  });

  final String product;
  final int? quantity;
  final int? deadlineDays;
  final int? ratePerUnit;
  final String buyerName;
}

/// Simple form with the same fields as the card. Owns its controllers so they
/// are disposed only after the sheet's exit animation finishes.
class _EditDetailsSheet extends StatefulWidget {
  const _EditDetailsSheet({
    required this.isTamil,
    required this.product,
    required this.quantity,
    required this.deadlineDays,
    required this.ratePerUnit,
    required this.buyerName,
  });

  final bool isTamil;
  final String product;
  final int quantity;
  final int deadlineDays;
  final int ratePerUnit;
  final String buyerName;

  @override
  State<_EditDetailsSheet> createState() => _EditDetailsSheetState();
}

class _EditDetailsSheetState extends State<_EditDetailsSheet> {
  late final TextEditingController _product = TextEditingController(
    text: widget.product,
  );
  late final TextEditingController _quantity = TextEditingController(
    text: '${widget.quantity}',
  );
  late final TextEditingController _days = TextEditingController(
    text: '${widget.deadlineDays}',
  );
  late final TextEditingController _rate = TextEditingController(
    text: '${widget.ratePerUnit}',
  );
  late final TextEditingController _buyer = TextEditingController(
    text: widget.buyerName,
  );

  @override
  void dispose() {
    _product.dispose();
    _quantity.dispose();
    _days.dispose();
    _rate.dispose();
    _buyer.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.of(context).pop(
      _EditedDetails(
        product: _product.text.trim(),
        quantity: int.tryParse(_quantity.text.trim()),
        deadlineDays: int.tryParse(_days.text.trim()),
        ratePerUnit: int.tryParse(_rate.text.trim()),
        buyerName: _buyer.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTa = widget.isTamil;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        KuralviSpacing.screenPadding,
        KuralviSpacing.s16,
        KuralviSpacing.screenPadding,
        MediaQuery.viewInsetsOf(context).bottom + KuralviSpacing.s24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isTa ? 'ஆர்டர் விவரங்களைத் திருத்து' : 'Edit order details',
              style: KuralviTypography.title,
            ),
            const SizedBox(height: KuralviSpacing.s16),
            TextField(
              key: const Key('l03_form_product'),
              controller: _product,
              decoration: const InputDecoration(labelText: 'Product'),
            ),
            const SizedBox(height: KuralviSpacing.s12),
            TextField(
              key: const Key('l03_form_quantity'),
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantity'),
            ),
            const SizedBox(height: KuralviSpacing.s12),
            TextField(
              key: const Key('l03_form_deadline'),
              controller: _days,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Deadline (days)'),
            ),
            const SizedBox(height: KuralviSpacing.s12),
            TextField(
              key: const Key('l03_form_rate'),
              controller: _rate,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Rate per bag (₹)'),
            ),
            const SizedBox(height: KuralviSpacing.s12),
            TextField(
              key: const Key('l03_form_buyer'),
              controller: _buyer,
              decoration: const InputDecoration(labelText: 'Buyer (optional)'),
            ),
            const SizedBox(height: KuralviSpacing.s16),
            PrimaryButton(
              key: const Key('l03_form_save_btn'),
              label: isTa ? 'மாற்றங்களைச் சேமி' : 'Save changes',
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}
