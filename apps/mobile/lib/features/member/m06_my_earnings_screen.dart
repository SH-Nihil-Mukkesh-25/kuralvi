import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart' as dom;
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/repositories/role_scoped_repository.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';

final class _CurrentOrderEarnings {
  const _CurrentOrderEarnings({
    required this.orderId,
    required this.shortProduct,
    required this.unit,
    required this.ratePerUnit,
    required this.assignedUnits,
    required this.completedUnits,
    required this.earnedSoFar,
    required this.paid,
    required this.moreWhenFinish,
    required this.total,
  });

  final String orderId;
  final String shortProduct;
  final String unit;
  final int ratePerUnit;
  final int assignedUnits;
  final int completedUnits;
  final int earnedSoFar;
  final int paid;
  final int moreWhenFinish;
  final int total;
}

final class _CalculationLine {
  const _CalculationLine({
    required this.orderId,
    required this.shortProduct,
    required this.ratePerUnit,
    required this.units,
    required this.amount,
  });

  final String orderId;
  final String shortProduct;
  final int ratePerUnit;
  final int units;
  final int amount;
}

final class _PaymentHistoryEntry {
  const _PaymentHistoryEntry({
    required this.id,
    required this.orderId,
    required this.orderTitle,
    required this.amount,
    required this.isPaid,
    required this.date,
    required this.method,
    required this.referenceNumber,
  });

  final String id;
  final String orderId;
  final String orderTitle;
  final int amount;
  final bool isPaid;
  final DateTime date;
  final String method;
  final String referenceNumber;
}

final class _EarningsViewData {
  const _EarningsViewData({
    required this.currentOrder,
    required this.totalEarnings,
    required this.last30DaysEarnings,
    required this.calculations,
    required this.history,
    this.dbEarningLineId,
  });

  final _CurrentOrderEarnings? currentOrder;
  final int totalEarnings;
  final int last30DaysEarnings;
  final List<_CalculationLine> calculations;
  final List<_PaymentHistoryEntry> history;
  final String? dbEarningLineId;

  int get heroReceived => currentOrder?.paid ?? totalEarnings;
  int get heroMoreWhenFinish => currentOrder?.moreWhenFinish ?? 0;
}

/// M06 — Member "My money" spoke screen: big received card, more-when-finish
/// line, speakable payment list with Paid / Coming pills, and receipt sheet.
class M06MyEarningsScreen extends ConsumerStatefulWidget {
  const M06MyEarningsScreen({
    this.speakOnOpen = false,
    this.explainOnOpen = false,
    super.key,
  });

  /// Opened by the voice question "how much have I earned?": answer aloud.
  final bool speakOnOpen;

  /// Opened by "why is my money less?": open or speak the explanation.
  final bool explainOnOpen;

  @override
  ConsumerState<M06MyEarningsScreen> createState() =>
      _M06MyEarningsScreenState();
}

class _M06MyEarningsScreenState extends ConsumerState<M06MyEarningsScreen> {
  bool _calcExpanded = false;
  bool _voiceAnswerDone = false;

  /// Runs once, after real data loads, for screens opened by a voice question.
  void _maybeAnswerVoiceQuestion(_EarningsViewData data, bool isTa) {
    if (_voiceAnswerDone || !(widget.speakOnOpen || widget.explainOnOpen)) {
      return;
    }
    _voiceAnswerDone = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.explainOnOpen && data.dbEarningLineId != null) {
        unawaited(context.push('/m/earnings/${data.dbEarningLineId}'));
        return;
      }
      if (widget.explainOnOpen) {
        setState(() => _calcExpanded = true);
        unawaited(speakUiSummary(ref, _whySpeech(data, isTa: isTa)));
        return;
      }
      unawaited(speakUiSummary(ref, _buildSpokenSummary(data, isTa: isTa)));
    });
  }

  /// Line-by-line reason in plain words. Explains the stored figures only;
  /// it never computes a new amount.
  static String _whySpeech(_EarningsViewData data, {required bool isTa}) {
    if (data.calculations.isEmpty) {
      return isTa
          ? 'இன்னும் கணக்கு இல்லை. தலைவியிடம் கேளுங்கள்.'
          : 'There is no calculation yet. Please ask your leader.';
    }
    return data.calculations.map((l) => _whyLine(l, isTa: isTa)).join(' ');
  }

  static String _whyLine(_CalculationLine l, {required bool isTa}) {
    final rate = spokenRupees(l.ratePerUnit, isTa: isTa);
    final total = spokenRupees(l.amount, isTa: isTa);
    return isTa
        ? '${l.shortProduct}: ${l.units} செய்தீர்கள், ஒன்றுக்கு $rate, '
              'மொத்தம் $total.'
        : '${l.shortProduct}: you made ${l.units}, at $rate each, so $total.';
  }

  Future<_EarningsViewData> _load() async {
    final profile = ref.read(activeProfileProvider);
    final db = ref.read(appDbProvider);
    final repo = ref.read(kuralviRepositoryProvider);
    final now = ref.read(nowProvider)();
    final isTa = ref.read(localeProvider).languageCode == 'ta';

    final dbLedgers = await db.getLedgersForGroup(profile.groupId);
    final dbOrders = await db.getOrdersForGroup(profile.groupId);
    if (dbLedgers.isNotEmpty || dbOrders.isNotEmpty) {
      return _loadFromDb(
        profile: profile,
        dbLedgers: dbLedgers,
        dbOrders: dbOrders,
        now: now,
        isTa: isTa,
      );
    }

    final allOrders = await repo.getOrders();
    final activeOrders = allOrders
        .where((o) => o.status == KuralviOrderStatus.active)
        .toList();
    final payments = await repo.getPayments(memberId: profile.id);

    _CurrentOrderEarnings? currentOrder;
    for (final o in activeOrders) {
      final alloc = o.allocations
          .where((a) => a.memberId == profile.id && a.assigned > 0)
          .firstOrNull;
      if (alloc == null) continue;
      final earnedSoFar = alloc.completed * o.ratePerUnit;
      final total = alloc.assigned * o.ratePerUnit;
      final paid = payments
          .where((p) => p.orderId == o.id && p.status == PaymentStatus.paid)
          .fold<int>(0, (s, p) => s + p.amount);
      final moreWhenFinish = math.max<int>(0, total - paid);
      final rawProduct = isTa ? o.productTa : o.product;
      currentOrder = _CurrentOrderEarnings(
        orderId: o.id,
        shortProduct: rawProduct.split(' (').first.trim(),
        unit: isTa && o.unit == 'bags' ? 'பைகள்' : o.unit,
        ratePerUnit: o.ratePerUnit,
        assignedUnits: alloc.assigned,
        completedUnits: alloc.completed,
        earnedSoFar: earnedSoFar,
        paid: paid,
        moreWhenFinish: moreWhenFinish,
        total: total,
      );
      break;
    }

    final totalEarnings = await repo.getMemberLifetimeEarnings(profile.id);
    final last30Days = payments
        .where(
          (p) =>
              p.status == PaymentStatus.paid &&
              p.paidAt != null &&
              now.difference(p.paidAt!).inDays <= 30,
        )
        .fold<int>(0, (s, p) => s + p.amount);

    final calculations = <_CalculationLine>[];
    for (final o in allOrders) {
      final alloc = o.allocations
          .where((a) => a.memberId == profile.id && a.completed > 0)
          .firstOrNull;
      if (alloc == null) continue;
      final rawProduct = isTa ? o.productTa : o.product;
      calculations.add(
        _CalculationLine(
          orderId: o.id,
          shortProduct: rawProduct.split(' (').first.trim(),
          ratePerUnit: o.ratePerUnit,
          units: alloc.completed,
          amount: alloc.completed * o.ratePerUnit,
        ),
      );
    }

    final orderById = {for (final o in allOrders) o.id: o};
    final sortedPayments = [...payments]
      ..sort((a, b) {
        final ad = a.paidAt ?? now;
        final bd = b.paidAt ?? now;
        return bd.compareTo(ad);
      });

    final history = <_PaymentHistoryEntry>[];
    for (final p in sortedPayments) {
      final order = orderById[p.orderId];
      final rawProduct = order == null
          ? p.orderId
          : (isTa ? order.productTa : order.product).split(' (').first.trim();
      history.add(
        _PaymentHistoryEntry(
          id: p.id,
          orderId: p.orderId,
          orderTitle: rawProduct,
          amount: p.amount,
          isPaid: p.status == PaymentStatus.paid,
          date: p.paidAt ?? order?.deadline ?? now,
          method: p.method,
          referenceNumber: 'UPI-${p.id.toUpperCase()}',
        ),
      );
    }

    return _EarningsViewData(
      currentOrder: currentOrder,
      totalEarnings: totalEarnings,
      last30DaysEarnings: last30Days,
      calculations: calculations,
      history: history,
    );
  }

  Future<_EarningsViewData> _loadFromDb({
    required ActiveProfile profile,
    required List<LedgerData> dbLedgers,
    required List<OrderData> dbOrders,
    required DateTime now,
    required bool isTa,
  }) async {
    final scopedRepo = ref.read(roleScopedRepoProvider);
    final viewer = ActiveViewer(
      profileId: profile.id,
      groupId: profile.groupId,
      role: profile.role,
    );
    final ledger = dbLedgers.firstOrNull;
    String? earningLineId;
    var earnedInr = 0;
    var units = 0;
    var rateInr = 70;
    if (ledger != null) {
      final linesRes = await scopedRepo.getLedgerLines(viewer, ledger.id);
      if (linesRes is dom.Ok<List<LedgerLineData>>) {
        final earningLine = linesRes.value
            .where((l) => l.kind == 'earning')
            .firstOrNull;
        earningLineId = earningLine?.id;
        units = earningLine?.units ?? 0;
        rateInr = (earningLine?.ratePaise ?? 7000) ~/ 100;
        earnedInr =
            linesRes.value.fold<int>(0, (s, l) => s + l.amountPaise) ~/ 100;
      }
    }
    final ord = dbOrders.firstOrNull;
    final ordName = ord == null
        ? 'Order'
        : (isTa ? ord.productNameTa : ord.productName);
    final isPaid = ledger?.status == 'paid';
    final current = ord == null
        ? null
        : _CurrentOrderEarnings(
            orderId: ord.id,
            shortProduct: ordName,
            unit: isTa ? 'பைகள்' : 'bags',
            ratePerUnit: rateInr,
            assignedUnits: units,
            completedUnits: units,
            earnedSoFar: earnedInr,
            paid: isPaid ? earnedInr : 0,
            moreWhenFinish: isPaid ? 0 : earnedInr,
            total: earnedInr,
          );
    final txnsRes = await scopedRepo.getPayoutTxnsForMember(viewer);
    final txns = switch (txnsRes) {
      dom.Ok(:final value) => value,
      dom.Err() => const <PayoutTxnData>[],
    };
    final firstTxnRef = txns.firstOrNull?.providerRef;
    final methodLabel = firstTxnRef != null && firstTxnRef.isNotEmpty
        ? 'UPI ($firstTxnRef)'
        : 'UPI';

    return _EarningsViewData(
      currentOrder: current,
      totalEarnings: earnedInr,
      last30DaysEarnings: earnedInr,
      calculations: [
        if (ord != null && units > 0)
          _CalculationLine(
            orderId: ord.id,
            shortProduct: ordName,
            ratePerUnit: rateInr,
            units: units,
            amount: earnedInr,
          ),
      ],
      history: [
        if (earnedInr > 0)
          _PaymentHistoryEntry(
            id: ledger?.id ?? 'db_pay',
            orderId: ord?.id ?? 'ord',
            orderTitle: ordName,
            amount: earnedInr,
            isPaid: isPaid,
            date: now,
            method: methodLabel,
            referenceNumber:
                firstTxnRef ?? 'UPI-${(ledger?.id ?? '001').toUpperCase()}',
          ),
      ],
      dbEarningLineId: earningLineId,
    );
  }

  String _rowSpeech(_PaymentHistoryEntry entry, {required bool isTa}) {
    final statusWord = entry.isPaid
        ? (isTa ? 'பெற்றது' : 'Paid')
        : (isTa ? 'வரவிருக்கிறது' : 'Coming');
    final amountWords = spokenRupees(entry.amount, isTa: isTa);
    final refPart = entry.method.contains('SIM_') ? ' ${entry.method}.' : '';
    return '${entry.orderTitle}. $amountWords, $statusWord.$refPart';
  }

  void _showReceiptSheet(_PaymentHistoryEntry entry, DateTime now, bool isTa) {
    final statusWord = entry.isPaid
        ? (isTa ? 'பெற்றது' : 'Paid')
        : (isTa ? 'வரவிருக்கிறது' : 'Coming');
    final amountWords = spokenRupees(entry.amount, isTa: isTa);
    final speech = isTa
        ? '${entry.orderTitle}. $amountWords $statusWord. '
              'எண் ${entry.referenceNumber}.'
        : '${entry.orderTitle}. $amountWords $statusWord. '
              'Reference ${entry.referenceNumber}.';

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(KuralviSpacing.s20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isTa ? 'ரசீது விவரம்' : 'Payment receipt',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    ReadAloudButton(
                      key: const Key('m06_receipt_speak_btn'),
                      onPressed: () => unawaited(speakUiSummary(ref, speech)),
                      color: KuralviColors.primary,
                    ),
                  ],
                ),
                const SizedBox(height: KuralviSpacing.s12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '₹${formatInr(entry.amount)}',
                        style: KuralviTypography.moneyDisplay.copyWith(
                          color: KuralviColors.primary,
                        ),
                      ),
                    ),
                    StatusPill(
                      fontSize: 14,
                      label: statusWord,
                      variant: entry.isPaid
                          ? StatusPillVariant.paid
                          : StatusPillVariant.pending,
                    ),
                  ],
                ),
                const SizedBox(height: KuralviSpacing.s16),
                _ReceiptDetailRow(
                  label: isTa ? 'ஆர்டர்' : 'Order',
                  value: '${entry.orderId} · ${entry.orderTitle}',
                ),
                _ReceiptDetailRow(
                  label: isTa ? 'தேதி' : 'Date',
                  value: _relativeDate(entry.date, now, isTa: isTa),
                ),
                _ReceiptDetailRow(
                  label: isTa ? 'முறை' : 'Method',
                  value: entry.method,
                ),
                _ReceiptDetailRow(
                  label: isTa ? 'குறிப்பு எண்' : 'Reference number',
                  value: entry.referenceNumber,
                ),
                const SizedBox(height: KuralviSpacing.s12),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final now = ref.watch(nowProvider)();
    ref.watch(dataRevisionProvider);

    return FutureBuilder<_EarningsViewData>(
      future: _load(),
      builder: (context, snapshot) {
        final data =
            snapshot.data ??
            const _EarningsViewData(
              currentOrder: null,
              totalEarnings: 0,
              last30DaysEarnings: 0,
              calculations: <_CalculationLine>[],
              history: <_PaymentHistoryEntry>[],
            );

        final current = data.currentOrder;
        final spokenSummary = _buildSpokenSummary(data, isTa: isTa);
        if (snapshot.hasData) _maybeAnswerVoiceQuestion(data, isTa);

        final isNewMemberEmpty =
            data.totalEarnings == 0 && data.history.isEmpty && current == null;

        return KuralviPageScaffold(
          title: isTa ? 'என் வருமானம்' : 'My Earnings',
          spokenSummary: spokenSummary,
          body: ListView(
            padding: memberScreenPadding(context),
            children: [
              _MoneyHeroCard(
                received: data.heroReceived,
                moreWhenFinish: data.heroMoreWhenFinish,
                totalEarnings: data.totalEarnings,
                isTa: isTa,
              ),
              if (data.dbEarningLineId != null) ...[
                const SizedBox(height: 20),
                FilledButton.tonal(
                  key: const Key('m06_why_btn'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 56),
                    textStyle: KuralviTypography.subtitle.copyWith(
                      fontSize: 18,
                    ),
                  ),
                  onPressed: () =>
                      context.push('/m/earnings/${data.dbEarningLineId}'),
                  child: Text(isTa ? 'விவரமாகப் பார்க்க' : 'Why this amount?'),
                ),
              ],
              if (data.calculations.isNotEmpty ||
                  data.dbEarningLineId != null) ...[
                const SizedBox(height: 20),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      InkWell(
                        key: const Key('m06_calc_toggle'),
                        borderRadius: BorderRadius.circular(
                          KuralviSpacing.radiusCard,
                        ),
                        onTap: () =>
                            setState(() => _calcExpanded = !_calcExpanded),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Padding(
                            padding: const EdgeInsets.all(KuralviSpacing.s16),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.calculate_outlined,
                                  color: KuralviColors.primary,
                                  size: 24,
                                ),
                                const SizedBox(width: KuralviSpacing.s12),
                                Expanded(
                                  child: Text(
                                    isTa
                                        ? 'எப்படி கணக்கிடப்பட்டது?'
                                        : 'How it is calculated',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                ),
                                Icon(
                                  _calcExpanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  color: KuralviColors.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_calcExpanded) ...[
                        const Divider(height: 1, color: KuralviColors.border),
                        Padding(
                          padding: const EdgeInsets.all(KuralviSpacing.s16),
                          child: Column(
                            children: [
                              for (final line in data.calculations)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: KuralviSpacing.s8,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${line.orderId} · '
                                          '${line.shortProduct}',
                                          style: memberBody16,
                                        ),
                                      ),
                                      const SizedBox(width: KuralviSpacing.s8),
                                      // Flexible so the sum wraps instead of
                                      // overflowing on 360dp phones.
                                      Flexible(
                                        child: Text(
                                          '₹${line.ratePerUnit} × '
                                          '${line.units} = '
                                          '₹${formatInr(line.amount)}',
                                          textAlign: TextAlign.end,
                                          style: memberBody16.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: KuralviColors.primaryDark,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Text(
                isTa ? 'பணம் பெற்ற வரலாறு' : 'Payments',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: KuralviSpacing.s12),
              if (isNewMemberEmpty || data.history.isEmpty)
                EmptyState(
                  icon: Icons.account_balance_wallet_outlined,
                  title: isTa ? 'பணம் பெற்ற வரலாறு' : 'Payments',
                  hint: isTa
                      ? 'இன்னும் வருமானம் இல்லை. '
                            'வேலை முடித்ததும் இங்கே காட்டும்.'
                      : 'No payments yet. When you finish work, '
                            'your money shows here.',
                )
              else
                for (var i = 0; i < data.history.length; i++) ...[
                  if (i > 0) const SizedBox(height: 14),
                  _PaymentHistoryCard(
                    entry: data.history[i],
                    now: now,
                    isTa: isTa,
                    onTap: () => _showReceiptSheet(data.history[i], now, isTa),
                    onSpeak: () => unawaited(
                      speakUiSummary(
                        ref,
                        _rowSpeech(data.history[i], isTa: isTa),
                      ),
                    ),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }

  static String _buildSpokenSummary(
    _EarningsViewData data, {
    required bool isTa,
  }) {
    final receivedWords = spokenRupees(data.heroReceived, isTa: isTa);
    final moreWords = spokenRupees(data.heroMoreWhenFinish, isTa: isTa);
    final refSuffix = data.history.firstOrNull?.method.contains('SIM_') ?? false
        ? ' ${data.history.first.method}.'
        : '';
    if (data.heroMoreWhenFinish > 0) {
      return isTa
          ? '$receivedWords பெற்றது. முடித்ததும் மேலும் '
                '$moreWords கிடைக்கும்.$refSuffix'
          : '$receivedWords received. $moreWords more when you '
                'finish.$refSuffix';
    }
    final totalWords = spokenRupees(data.totalEarnings, isTa: isTa);
    return isTa
        ? 'மொத்த வருமானம் $totalWords.$refSuffix'
        : 'You received $totalWords in total.$refSuffix';
  }
}

class _MoneyHeroCard extends StatelessWidget {
  const _MoneyHeroCard({
    required this.received,
    required this.moreWhenFinish,
    required this.totalEarnings,
    required this.isTa,
  });

  final int received;
  final int moreWhenFinish;
  final int totalEarnings;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(KuralviSpacing.s20),
      decoration: BoxDecoration(
        color: memberCreamBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: KuralviColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: KuralviColors.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.currency_rupee_rounded,
                  color: memberCreamAccent,
                  size: 24,
                ),
              ),
              const SizedBox(width: KuralviSpacing.s12),
              Expanded(
                child: Text(
                  isTa
                      ? '₹${formatInr(received)} பெற்றது'
                      : '₹${formatInr(received)} received',
                  key: const Key('m06_hero_received'),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: status.paidText,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          if (received > 0) ...[
            const SizedBox(height: KuralviSpacing.s12),
            RupeeNotesView(rupees: received),
          ],
          if (moreWhenFinish > 0) ...[
            const SizedBox(height: KuralviSpacing.s8),
            Text(
              isTa
                  ? 'முடித்ததும் மேலும் ₹${formatInr(moreWhenFinish)} '
                        'கிடைக்கும்'
                  : '₹${formatInr(moreWhenFinish)} more when you finish',
              key: const Key('m06_hero_more'),
              style: memberBody18.copyWith(color: KuralviColors.textSecondary),
            ),
          ],
          if (totalEarnings > received) ...[
            const SizedBox(height: KuralviSpacing.s12),
            const Divider(height: 1, color: KuralviColors.border),
            const SizedBox(height: KuralviSpacing.s12),
            Text(
              isTa
                  ? 'மொத்த வருமானம்: ₹${formatInr(totalEarnings)}'
                  : 'Total earned so far: ₹${formatInr(totalEarnings)}',
              style: memberBody16.copyWith(
                color: KuralviColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaymentHistoryCard extends StatelessWidget {
  const _PaymentHistoryCard({
    required this.entry,
    required this.now,
    required this.isTa,
    required this.onTap,
    required this.onSpeak,
  });

  final _PaymentHistoryEntry entry;
  final DateTime now;
  final bool isTa;
  final VoidCallback onTap;
  final VoidCallback onSpeak;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final statusLabel = entry.isPaid
        ? (isTa ? 'பெற்றது' : 'Paid')
        : (isTa ? 'வரவிருக்கிறது' : 'Coming');

    return Material(
      color: KuralviColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: KuralviColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('m06_pay_row_${entry.id}'),
        onTap: onTap,
        onLongPress: onSpeak,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.orderTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: memberBody18.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${_relativeDate(entry.date, now, isTa: isTa)} · '
                        '${entry.method}',
                        style: memberSecondary14,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: KuralviSpacing.s12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '₹${formatInr(entry.amount)}',
                      style: memberBody18.copyWith(
                        fontWeight: FontWeight.w700,
                        color: entry.isPaid
                            ? status.paidText
                            : KuralviColors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 4),
                    StatusPill(
                      fontSize: 14,
                      label: statusLabel,
                      variant: entry.isPaid
                          ? StatusPillVariant.paid
                          : StatusPillVariant.pending,
                    ),
                  ],
                ),
                const SizedBox(width: KuralviSpacing.s4),
                ReadAloudButton(
                  key: Key('m06_pay_speak_${entry.id}'),
                  onPressed: onSpeak,
                  color: KuralviColors.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReceiptDetailRow extends StatelessWidget {
  const _ReceiptDetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: memberSecondary14)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: memberBody16.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

String _relativeDate(DateTime dt, DateTime now, {required bool isTa}) {
  final days = math.max(0, now.difference(dt).inDays);
  if (days == 0) return isTa ? 'இன்று' : 'Today';
  if (days == 1) return isTa ? 'நேற்று' : '1 day ago';
  return isTa ? '$days நாட்களுக்கு முன்' : '$days days ago';
}
