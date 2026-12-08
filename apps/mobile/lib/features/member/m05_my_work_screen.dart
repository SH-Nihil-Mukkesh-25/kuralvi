import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/item_sync_badge.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';

final class _ActiveWorkItem {
  const _ActiveWorkItem({
    required this.order,
    required this.shortProduct,
    required this.assigned,
    required this.completed,
    required this.daysLeft,
    required this.perDayTarget,
    required this.isBehind,
    required this.reports,
  });

  final Order order;
  final String shortProduct;
  final int assigned;
  final int completed;
  final int daysLeft;
  final int perDayTarget;
  final bool isBehind;
  final List<ProgressReport> reports;

  double get progress =>
      assigned <= 0 ? 0.0 : (completed / assigned).clamp(0, 1);

  int get totalEarnInr => assigned * order.ratePerUnit;
}

final class _FinishedWorkItem {
  const _FinishedWorkItem({
    required this.order,
    required this.shortProduct,
    required this.assigned,
    required this.completed,
    required this.paidInr,
    required this.isPaid,
  });

  final Order order;
  final String shortProduct;
  final int assigned;
  final int completed;
  final int paidInr;
  final bool isPaid;
}

final class _MyWorkViewData {
  const _MyWorkViewData({required this.active, required this.finished});

  final List<_ActiveWorkItem> active;
  final List<_FinishedWorkItem> finished;
}

/// Member "My work" spoke screen: shows assignment, order ID, rate, total
/// payout, deadline date, history of reports, and finished orders.
class M05MyWorkScreen extends ConsumerStatefulWidget {
  const M05MyWorkScreen({super.key});

  @override
  ConsumerState<M05MyWorkScreen> createState() => _M05MyWorkScreenState();
}

class _M05MyWorkScreenState extends ConsumerState<M05MyWorkScreen> {
  bool _finishedExpanded = true;

  Future<_MyWorkViewData> _load(WidgetRef ref) async {
    final profile = ref.read(activeProfileProvider);
    final repo = ref.read(kuralviRepositoryProvider);
    final now = ref.read(nowProvider)();
    final isTa = ref.read(localeProvider).languageCode == 'ta';
    final today = DateTime.utc(now.year, now.month, now.day);

    final activeOrders = await repo.getOrders(
      status: KuralviOrderStatus.active,
    );
    final completedOrders = await repo.getOrders(
      status: KuralviOrderStatus.completed,
    );
    final payments = await repo.getPayments(memberId: profile.id);

    final active = <_ActiveWorkItem>[];
    for (final order in activeOrders) {
      final alloc = order.allocations
          .where((a) => a.memberId == profile.id && a.assigned > 0)
          .firstOrNull;
      if (alloc == null) continue;

      final remaining = math.max(0, alloc.assigned - alloc.completed);
      final due = DateTime.utc(
        order.deadline.year,
        order.deadline.month,
        order.deadline.day,
      );
      final daysLeft = math.max(1, due.difference(today).inDays);
      final perDay = remaining == 0
          ? 0
          : (remaining + daysLeft - 1) ~/ daysLeft;

      final alerts = await repo.delayAlerts(order.id);
      final isBehind = alerts.any((a) => a.memberId == profile.id);
      final reports = await repo.getProgressReports(
        orderId: order.id,
        memberId: profile.id,
      );

      final rawProduct = isTa ? order.productTa : order.product;
      active.add(
        _ActiveWorkItem(
          order: order,
          shortProduct: rawProduct.split(' (').first.trim(),
          assigned: alloc.assigned,
          completed: alloc.completed,
          daysLeft: daysLeft,
          perDayTarget: perDay,
          isBehind: isBehind,
          reports: reports,
        ),
      );
    }

    final sortedCompleted = [...completedOrders]
      ..sort((a, b) {
        final aTime = a.completedAt ?? a.deadline;
        final bTime = b.completedAt ?? b.deadline;
        return bTime.compareTo(aTime);
      });

    final finished = <_FinishedWorkItem>[];
    for (final order in sortedCompleted) {
      final alloc = order.allocations
          .where((a) => a.memberId == profile.id && a.assigned > 0)
          .firstOrNull;
      if (alloc == null) continue;

      final orderPayments = payments.where((p) => p.orderId == order.id);
      final paidInr = orderPayments
          .where((p) => p.status == PaymentStatus.paid)
          .fold<int>(0, (sum, p) => sum + p.amount);
      final isPaid =
          paidInr > 0 ||
          orderPayments.any((p) => p.status == PaymentStatus.paid);
      final displayInr = paidInr > 0
          ? paidInr
          : alloc.completed * order.ratePerUnit;

      final rawProduct = isTa ? order.productTa : order.product;
      finished.add(
        _FinishedWorkItem(
          order: order,
          shortProduct: rawProduct.split(' (').first.trim(),
          assigned: alloc.assigned,
          completed: alloc.completed,
          paidInr: displayInr,
          isPaid: isPaid,
        ),
      );
    }

    return _MyWorkViewData(active: active, finished: finished);
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final now = ref.watch(nowProvider)();
    ref.watch(dataRevisionProvider);

    return FutureBuilder<_MyWorkViewData>(
      future: _load(ref),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final active = data?.active ?? const <_ActiveWorkItem>[];
        final finished = data?.finished ?? const <_FinishedWorkItem>[];

        final spokenSummary = _buildSpokenSummary(active, isTa: isTa);

        return KuralviPageScaffold(
          title: isTa ? 'என் வேலை' : 'My Work',
          spokenSummary: spokenSummary,
          body:
              snapshot.connectionState == ConnectionState.waiting &&
                  data == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: memberScreenPadding(context),
                  children: [
                    if (active.isEmpty)
                      EmptyState(
                        icon: Icons.work_outline_rounded,
                        title: isTa ? 'என் வேலை' : 'My work',
                        hint: isTa
                            ? 'இன்னும் வேலை இல்லை. தலைவி இங்கே அனுப்புவார்.'
                            : 'No work yet. Your leader will send it here.',
                      )
                    else
                      for (final item in active) ...[
                        _ActiveWorkCard(
                          item: item,
                          now: now,
                          isTa: isTa,
                          onSpeak: () => unawaited(
                            speakUiSummary(ref, _cardSpeech(item, isTa: isTa)),
                          ),
                          onUpdateProgress: () => context.push(
                            '/m/work/${item.order.id}/report?listen=1',
                          ),
                        ),
                        const SizedBox(height: KuralviSpacing.s16),
                      ],
                    if (finished.isNotEmpty) ...[
                      SectionCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            InkWell(
                              key: const Key('m05_finished_toggle'),
                              borderRadius: BorderRadius.circular(
                                KuralviSpacing.radiusCard,
                              ),
                              onTap: () {
                                setState(
                                  () => _finishedExpanded = !_finishedExpanded,
                                );
                              },
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 56,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(
                                    KuralviSpacing.s16,
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.check_circle_outline_rounded,
                                        color: KuralviColors.success,
                                        size: 24,
                                      ),
                                      const SizedBox(width: KuralviSpacing.s8),
                                      Expanded(
                                        child: Text(
                                          isTa
                                              ? 'முடித்த வேலைகள் '
                                                    '(${finished.length})'
                                              : 'Finished work '
                                                    '(${finished.length})',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                        ),
                                      ),
                                      Icon(
                                        _finishedExpanded
                                            ? Icons.expand_less_rounded
                                            : Icons.expand_more_rounded,
                                        color: KuralviColors.textSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (_finishedExpanded)
                              for (var i = 0; i < finished.length; i++) ...[
                                const Divider(
                                  height: 1,
                                  color: KuralviColors.border,
                                ),
                                _FinishedWorkRow(item: finished[i], isTa: isTa),
                              ],
                          ],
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
    List<_ActiveWorkItem> active, {
    required bool isTa,
  }) {
    if (active.isEmpty) {
      return isTa ? 'என் வேலை. இன்னும் வேலை இல்லை.' : 'My work. No work yet.';
    }
    return _cardSpeech(active.first, isTa: isTa);
  }

  static String _cardSpeech(_ActiveWorkItem item, {required bool isTa}) {
    final totalWords = spokenRupees(item.totalEarnInr, isTa: isTa);
    final rateWords = spokenRupees(item.order.ratePerUnit, isTa: isTa);
    final unit = isTa && item.order.unit == 'bags' ? 'பைகள்' : item.order.unit;
    if (isTa) {
      return '${item.shortProduct}. உங்கள் பங்கு ${item.assigned} $unit. '
          '${item.assigned} இல் ${item.completed} முடிந்தது. '
          'கூலி $rateWords. மொத்தம் $totalWords கிடைக்கும்.';
    }
    return '${item.shortProduct}, ${item.order.id}. '
        'Your share is ${item.assigned} $unit. '
        '${item.completed} of ${item.assigned} $unit done. '
        '$rateWords a ${_singular(unit)}. You will get $totalWords.';
  }
}

class _ActiveWorkCard extends StatelessWidget {
  const _ActiveWorkCard({
    required this.item,
    required this.now,
    required this.isTa,
    required this.onSpeak,
    required this.onUpdateProgress,
  });

  final _ActiveWorkItem item;
  final DateTime now;
  final bool isTa;
  final VoidCallback onSpeak;
  final VoidCallback onUpdateProgress;

  @override
  Widget build(BuildContext context) {
    final order = item.order;
    final status = KuralviStatus.of(context);
    final unit = isTa && order.unit == 'bags' ? 'பைகள்' : order.unit;
    final singularUnit = isTa && order.unit == 'bags'
        ? 'பை'
        : _singular(order.unit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: KuralviSpacing.s16,
                  vertical: KuralviSpacing.s12,
                ),
                decoration: const BoxDecoration(
                  color: memberMintBg,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(KuralviSpacing.radiusCard),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: KuralviColors.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.shopping_bag_outlined,
                        color: memberMintAccent,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: KuralviSpacing.s12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.shortProduct,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(color: KuralviColors.textPrimary),
                          ),
                          Text(
                            order.id,
                            style: memberSecondary14.copyWith(
                              color: memberMintAccent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ReadAloudButton(
                      onPressed: onSpeak,
                      color: memberMintAccent,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(KuralviSpacing.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isTa
                          ? 'உங்கள் பங்கு: ${item.assigned} $unit'
                          : 'Your share: ${item.assigned} $unit',
                      style: memberBody18.copyWith(
                        color: KuralviColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: KuralviSpacing.s8),
                    Text(
                      isTa
                          ? '${item.assigned} இல் ${item.completed} '
                                '$unit முடிந்தது'
                          : '${item.completed} of ${item.assigned} $unit done',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: KuralviSpacing.s12),
                    // Bag pictures instead of a percent bar, plus a
                    // green / yellow / red light members read at a glance.
                    BagProgressView(
                      done: item.completed,
                      total: item.assigned,
                      iconSize: 22,
                      isTa: isTa,
                    ),
                    const SizedBox(height: KuralviSpacing.s8),
                    WorkLightBadge(
                      light: workLightFor(
                        assigned: item.assigned,
                        completed: item.completed,
                        daysLeft: item.daysLeft,
                        isBehind: item.isBehind,
                      ),
                      isTa: isTa,
                    ),
                    const SizedBox(height: KuralviSpacing.s16),
                    Row(
                      children: [
                        const Icon(
                          Icons.currency_rupee_rounded,
                          size: 20,
                          color: KuralviColors.primary,
                        ),
                        const SizedBox(width: KuralviSpacing.s8),
                        Expanded(
                          child: Text(
                            isTa
                                ? 'ஒரு $singularUnit ₹${order.ratePerUnit} · '
                                      'நீங்கள் பெறுவது '
                                      '₹${formatInr(item.totalEarnInr)}'
                                : '₹${order.ratePerUnit} a $singularUnit · '
                                      'You will get '
                                      '₹${formatInr(item.totalEarnInr)}',
                            style: memberBody18.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: KuralviSpacing.s12),
                    Row(
                      children: [
                        const Icon(
                          Icons.calendar_today_outlined,
                          size: 20,
                          color: KuralviColors.textSecondary,
                        ),
                        const SizedBox(width: KuralviSpacing.s8),
                        Expanded(
                          child: Text(
                            isTa
                                ? 'கடைசி நாள் '
                                      '${_formatShortDate(order.deadline)} '
                                      '(${item.daysLeft} நாள் மீதம்)'
                                : 'Deadline '
                                      '${_formatShortDate(order.deadline)} '
                                      '(${item.daysLeft} days left)',
                            style: memberBody16.copyWith(
                              color: KuralviColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (item.isBehind) ...[
                      const SizedBox(height: KuralviSpacing.s12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(KuralviSpacing.s12),
                        decoration: BoxDecoration(
                          color: status.warnContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          isTa
                              ? 'கொஞ்சம் பின்னால் உள்ளீர்கள். தினமும் '
                                    '${item.perDayTarget} $unit செய்தால் '
                                    'நேரத்தில் முடியும்.'
                              : 'A little behind. ${item.perDayTarget} $unit '
                                    'a day will finish on time.',
                          style: memberBody16.copyWith(
                            color: status.warnText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: KuralviSpacing.s16),
                    FilledButton(
                      key: Key('m05_update_btn_${order.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(double.infinity, 56),
                        padding: const EdgeInsets.symmetric(
                          horizontal: KuralviSpacing.s16,
                          vertical: KuralviSpacing.s8,
                        ),
                        textStyle: KuralviTypography.subtitle.copyWith(
                          fontSize: 18,
                        ),
                      ),
                      onPressed: onUpdateProgress,
                      child: memberButtonChild(
                        icon: Icons.mic_rounded,
                        label: isTa
                            ? 'இன்றைய வேலையைச் சொல்லுங்கள்'
                            : "Tell today's work",
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: KuralviSpacing.s16),
        Text(
          isTa ? 'பதிவு வரலாறு' : 'History of reports',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: KuralviSpacing.s12),
        if (item.reports.isEmpty)
          EmptyState(
            icon: Icons.history_rounded,
            title: isTa ? 'பதிவு வரலாறு' : 'History of reports',
            hint: isTa
                ? 'உங்கள் பதிவுகள் இங்கே தோன்றும்.'
                : 'Your reports will appear here.',
          )
        else
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < item.reports.length; i++) ...[
                  if (i > 0)
                    const Divider(height: 1, color: KuralviColors.border),
                  _ReportHistoryTile(
                    report: item.reports[i],
                    unit: unit,
                    now: now,
                    isTa: isTa,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _ReportHistoryTile extends StatelessWidget {
  const _ReportHistoryTile({
    required this.report,
    required this.unit,
    required this.now,
    required this.isTa,
  });

  final ProgressReport report;
  final String unit;
  final DateTime now;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final days = math.max(0, now.difference(report.reportedAt).inDays);
    final when = days == 0
        ? (isTa ? 'இன்று' : 'Today')
        : days == 1
        ? (isTa ? 'நேற்று' : 'Yesterday')
        : (isTa ? '$days நாட்களுக்கு முன்' : '$days days ago');

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KuralviSpacing.s16,
        vertical: KuralviSpacing.s12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: KuralviSpacing.s8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '+${report.units} $unit',
                      style: memberBody18.copyWith(
                        fontWeight: FontWeight.w600,
                        color: KuralviColors.primary,
                      ),
                    ),
                    Text(when, style: memberSecondary14),
                  ],
                ),
                if (report.transcript.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    report.transcript,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: memberSecondary14,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: KuralviSpacing.s8),
          ItemSyncBadge(itemId: report.id),
        ],
      ),
    );
  }
}

class _FinishedWorkRow extends StatelessWidget {
  const _FinishedWorkRow({required this.item, required this.isTa});

  final _FinishedWorkItem item;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final paidLabel = item.isPaid
        ? (isTa
              ? '₹${formatInr(item.paidInr)} செலுத்தப்பட்டது ✓'
              : '₹${formatInr(item.paidInr)} paid ✓')
        : '₹${formatInr(item.paidInr)}';

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KuralviSpacing.s16,
        vertical: KuralviSpacing.s12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${item.order.id} · ${item.shortProduct}',
                  style: memberBody16.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.completed}/${item.assigned}',
                  style: memberSecondary14,
                ),
              ],
            ),
          ),
          const SizedBox(width: KuralviSpacing.s8),
          Flexible(
            child: Text(
              paidLabel,
              textAlign: TextAlign.end,
              style: memberBody16.copyWith(
                fontWeight: FontWeight.w600,
                color: item.isPaid
                    ? KuralviColors.success
                    : KuralviColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _singular(String unit) =>
    unit.endsWith('s') ? unit.substring(0, unit.length - 1) : unit;

String _formatShortDate(DateTime dt) {
  const months = [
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
  final local = dt.toLocal();
  return '${local.day} ${months[local.month - 1]}';
}
