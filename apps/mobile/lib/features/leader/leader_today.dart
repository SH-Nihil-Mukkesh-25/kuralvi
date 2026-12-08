import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart' show Role;
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Local hour after which members with work left and no report today get one
/// gentle reminder, so the leader does not have to chase them by phone.
const int kAutoReminderHour = 18;

typedef ReminderTarget = ({String orderId, String memberId});

/// Key that marks "[memberId] was already reminded on this local day".
String autoReminderKey(DateTime nowLocal, String memberId) =>
    '${nowLocal.year}-${nowLocal.month}-${nowLocal.day}|$memberId';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Members to remind now: after [cutoffHour], each member with work left on an
/// active order and no progress report today, at most once per day.
List<ReminderTarget> autoReminderTargets({
  required List<Order> activeOrders,
  required List<ProgressReport> reports,
  required Set<String> alreadyReminded,
  required DateTime nowLocal,
  int cutoffHour = kAutoReminderHour,
}) {
  if (nowLocal.hour < cutoffHour) return const [];
  final reportedToday = <String>{
    for (final r in reports)
      if (_sameDay(r.reportedAt.toLocal(), nowLocal)) r.memberId,
  };
  final picked = <String>{};
  final targets = <ReminderTarget>[];
  for (final order in activeOrders) {
    for (final line in order.allocations) {
      final id = line.memberId;
      if (line.remaining <= 0 ||
          reportedToday.contains(id) ||
          picked.contains(id) ||
          alreadyReminded.contains(autoReminderKey(nowLocal, id))) {
        continue;
      }
      picked.add(id);
      targets.add((orderId: order.id, memberId: id));
    }
  }
  return targets;
}

/// Spoken day-end summary for the leader. Uses only stored figures.
String leaderDayEndSummary({
  required int unitsDoneToday,
  required int membersBehind,
  required int dueRupees,
  required int dueMembers,
  required bool isTa,
}) {
  if (isTa) {
    final done = unitsDoneToday > 0
        ? 'இன்று $unitsDoneToday வேலைகள் முடிந்தன. '
        : 'இன்று இன்னும் வேலை பதிவு இல்லை. ';
    final behind = membersBehind > 0
        ? '$membersBehind பேர் பின்தங்கியுள்ளனர். '
        : 'அனைவரும் சரியான வேகத்தில் உள்ளனர். ';
    final owe = dueRupees > 0
        ? '$dueMembers பேருக்கு ${spokenRupees(dueRupees, isTa: true)} '
              'கொடுக்க வேண்டும்.'
        : 'அனைவருக்கும் பணம் கொடுக்கப்பட்டது.';
    return '$done$behind$owe';
  }
  final done = unitsDoneToday > 0
      ? 'Today $unitsDoneToday pieces were finished. '
      : 'No work reported today yet. ';
  final behind = membersBehind > 0
      ? '$membersBehind members are behind. '
      : 'Everyone is on track. ';
  final owe = dueRupees > 0
      ? 'You owe $dueMembers members '
            '${spokenRupees(dueRupees, isTa: false)}.'
      : 'All members are paid.';
  return '$done$behind$owe';
}

/// Day keys of reminders already sent this app session.
final autoRemindedProvider = StateProvider<Set<String>>((_) => const {});

/// "Today" card on Leader Home: hear the day in one tap, and see who got the
/// automatic evening reminder.
class LeaderTodayCard extends ConsumerStatefulWidget {
  const LeaderTodayCard({
    required this.activeOrders,
    required this.membersBehind,
    required this.dueRupees,
    required this.dueMembers,
    required this.isTa,
    super.key,
  });

  final List<Order> activeOrders;
  final int membersBehind;
  final int dueRupees;
  final int dueMembers;
  final bool isTa;

  @override
  ConsumerState<LeaderTodayCard> createState() => _LeaderTodayCardState();
}

class _LeaderTodayCardState extends ConsumerState<LeaderTodayCard> {
  int _unitsToday = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAndChase());
  }

  Future<void> _loadAndChase() async {
    final repo = ref.read(kuralviRepositoryProvider);
    final now = ref.read(nowProvider)().toLocal();
    final List<ProgressReport> reports;
    try {
      reports = await repo.getProgressReports();
    } on Object catch (_) {
      return; // The card still offers the summary with what it has.
    }
    final units = reports
        .where((r) => _sameDay(r.reportedAt.toLocal(), now))
        .fold<int>(0, (sum, r) => sum + r.units);
    if (mounted) setState(() => _unitsToday = units);
    if (!mounted || ref.read(activeProfileProvider).role != Role.leader) {
      return;
    }
    await _chase(now, reports);
  }

  Future<void> _chase(DateTime now, List<ProgressReport> reports) async {
    final repo = ref.read(kuralviRepositoryProvider);
    final targets = autoReminderTargets(
      activeOrders: widget.activeOrders,
      reports: reports,
      alreadyReminded: ref.read(autoRemindedProvider),
      nowLocal: now,
    );
    final keys = <String>{};
    for (final t in targets) {
      try {
        await repo.sendReminder(orderId: t.orderId, memberId: t.memberId);
        keys.add(autoReminderKey(now, t.memberId));
      } on Object catch (_) {
        // Skip members whose work changed meanwhile.
      }
    }
    if (!mounted || keys.isEmpty) return;
    ref.read(autoRemindedProvider.notifier).state = {
      ...ref.read(autoRemindedProvider),
      ...keys,
    };
  }

  String get _summary => leaderDayEndSummary(
    unitsDoneToday: _unitsToday,
    membersBehind: widget.membersBehind,
    dueRupees: widget.dueRupees,
    dueMembers: widget.dueMembers,
    isTa: widget.isTa,
  );

  @override
  Widget build(BuildContext context) {
    final isTa = widget.isTa;
    final now = ref.watch(nowProvider)().toLocal();
    final dayPrefix = autoReminderKey(now, '');
    final reminded = ref
        .watch(autoRemindedProvider)
        .where((k) => k.startsWith(dayPrefix))
        .length;
    return Material(
      key: const Key('l01_today_card'),
      color: KuralviColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: KuralviColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(KuralviSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(isTa ? 'இன்று' : 'Today', style: KuralviTypography.subtitle),
            const SizedBox(height: KuralviSpacing.s4),
            Text(
              _summary,
              key: const Key('l01_today_summary'),
              style: KuralviTypography.body,
            ),
            const SizedBox(height: KuralviSpacing.s12),
            FilledButton.tonalIcon(
              key: const Key('l01_day_summary_btn'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: () => unawaited(speakUiSummary(ref, _summary)),
              icon: const Icon(Icons.volume_up_rounded),
              label: Text(
                isTa ? 'இன்றைய சுருக்கம் கேள்' : "Hear today's summary",
              ),
            ),
            if (reminded > 0) ...[
              const SizedBox(height: KuralviSpacing.s8),
              _ReminderNote(count: reminded, isTa: isTa),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReminderNote extends StatelessWidget {
  const _ReminderNote({required this.count, required this.isTa});

  final int count;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const Key('l01_auto_reminder_note'),
      children: [
        const Icon(Icons.notifications_active_outlined, size: 18),
        const SizedBox(width: KuralviSpacing.s8),
        Expanded(
          child: Text(
            isTa
                ? '$count பேருக்கு மாலை நினைவூட்டல் அனுப்பப்பட்டது'
                : 'Auto-reminder sent to $count '
                      '${count == 1 ? 'member' : 'members'} '
                      '(after 6 pm, no report today)',
            style: KuralviTypography.caption,
          ),
        ),
      ],
    );
  }
}
