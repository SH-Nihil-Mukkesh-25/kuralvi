import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart' show Role;
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/leader/leader_today.dart';
import 'package:kuralvi_mobile/features/leader/shared/order_progress.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';
import 'package:kuralvi_mobile/widgets/leader_ui_chrome.dart';

/// One alert paired with the order it belongs to.
typedef _AlertEntry = ({OrderDelayAlert alert, Order order});

final class _LeaderHomeViewData {
  const _LeaderHomeViewData({
    required this.shg,
    required this.leaderFirstName,
    required this.metrics,
    required this.activeOrders,
    required this.alerts,
    required this.behindOrderIds,
    required this.dueMemberCount,
    required this.unreadCount,
    required this.recentActivity,
    required this.now,
  });

  final Shg shg;
  final String leaderFirstName;
  final ShgDashboardMetrics metrics;
  final List<Order> activeOrders;
  final List<_AlertEntry> alerts;
  final Set<String> behindOrderIds;
  final int dueMemberCount;
  final int unreadCount;
  final List<ActivityItem> recentActivity;
  final DateTime now;
}

/// Leader Home: editorial greeting, compact SHG Assistant hero, priority
/// money + 3-up metric bento, focused top alert, clean order cards,
/// 2x2 quick actions, and scannable activity.
class L01LeaderHomeScreen extends ConsumerStatefulWidget {
  const L01LeaderHomeScreen({super.key});

  @override
  ConsumerState<L01LeaderHomeScreen> createState() =>
      _L01LeaderHomeScreenState();
}

class _L01LeaderHomeScreenState extends ConsumerState<L01LeaderHomeScreen> {
  Future<_LeaderHomeViewData>? _future;
  int _loadedRevision = -1;

  Future<_LeaderHomeViewData> _load() async {
    final profile = ref.read(activeProfileProvider);
    if (profile.role == Role.leader) {
      await ref
          .read(orderMonitorProvider)
          .runOnAppOpen(groupId: profile.groupId);
    }
    final repo = ref.read(kuralviRepositoryProvider);
    final now = ref.read(nowProvider)();

    final shg = await repo.getShg();
    final members = await repo.getMembers();
    final metrics = await repo.getDashboardMetrics();
    final activeOrders = await repo.getOrders(
      status: KuralviOrderStatus.active,
    );
    final activity = await repo.getActivity();
    final payments = await repo.getPayments();

    Member? leader;
    for (final m in members) {
      if (m.id == shg.leaderId || m.role == MemberRole.leader) {
        leader = m;
        break;
      }
    }
    final leaderName = leader?.name ?? ref.read(activeProfileProvider).name;

    final alerts = <_AlertEntry>[];
    final behindOrderIds = <String>{};
    for (final order in activeOrders) {
      final orderAlerts = await repo.delayAlerts(order.id);
      if (orderIsBehind(orderAlerts)) behindOrderIds.add(order.id);
      for (final a in orderAlerts) {
        alerts.add((alert: a, order: order));
      }
    }
    alerts.sort((a, b) => b.alert.behindUnits.compareTo(a.alert.behindUnits));

    final dueMembers = <String>{
      for (final p in payments)
        if (p.status == PaymentStatus.due) p.memberId,
    };

    var unread = 0;
    try {
      final messages = await repo.getMessages(shg.leaderId);
      unread = messages.where((m) => !m.isRead).length;
    } on Object catch (_) {
      unread = 0;
    }

    return _LeaderHomeViewData(
      shg: shg,
      leaderFirstName: _firstName(leaderName),
      metrics: metrics,
      activeOrders: activeOrders,
      alerts: alerts,
      behindOrderIds: behindOrderIds,
      dueMemberCount: dueMembers.length,
      unreadCount: unread,
      recentActivity: activity.take(3).toList(growable: false),
      now: now,
    );
  }

  void _reload() {
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    final revision = ref.watch(dataRevisionProvider);
    if (_future == null || revision != _loadedRevision) {
      _loadedRevision = revision;
      _future = _load();
    }
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final isOperator = ref.watch(activeProfileProvider).role == Role.operator;
    final padding = kuralviScreenPadding(context);

    return FutureBuilder<_LeaderHomeViewData>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final spoken = _buildSpokenSummary(data, isTa: isTa);

        return KuralviPageScaffold(
          title: 'Kuralvi',
          centerTitle: true,
          titleWidget: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const KuralviCollectiveMark(),
              const SizedBox(width: KuralviSpacing.s8),
              Text(
                'Kuralvi',
                style: KuralviTypography.title.copyWith(
                  color: KuralviColors.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          isTabRoot: true,
          isHomeTab: true,
          showBell: true,
          unreadCount: data?.unreadCount ?? 0,
          hasUnreadNotifications: (data?.unreadCount ?? 0) > 0,
          onBellPressed: () => context.push('/l/announce'),
          spokenSummary: spoken,
          body: RefreshIndicator(
            color: KuralviColors.primary,
            onRefresh: () async {
              _reload();
              try {
                await _future;
              } on Object catch (_) {
                // The error surface below explains what failed.
              }
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              children: [
                if (snapshot.hasError)
                  _ErrorSurface(isTa: isTa, onRetry: _reload)
                else if (data == null)
                  const _HomeSkeleton()
                else
                  ..._sections(context, data, isTa, isOperator),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _sections(
    BuildContext context,
    _LeaderHomeViewData data,
    bool isTa,
    bool isOperator,
  ) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    const gap14 = SizedBox(height: 14);
    const gap20 = SizedBox(height: KuralviSpacing.s20);

    return [
      _GreetingHeader(
        data: data,
        isTa: isTa,
        isOperator: isOperator,
        scale: scale,
      ),
      gap14,
      _SpeakAssistantHero(
        isTa: isTa,
        onTap: () => unawaited(context.push('/l/intake')),
      ),
      gap14,
      _PriorityMetricsBento(
        data: data,
        isTa: isTa,
        isOperator: isOperator,
        scale: scale,
      ),
      gap20,
      _NeedsYouSection(alerts: data.alerts, isTa: isTa),
      gap20,
      LeaderTodayCard(
        key: ValueKey('l01_today_$_loadedRevision'),
        activeOrders: data.activeOrders,
        membersBehind: {for (final a in data.alerts) a.alert.memberId}.length,
        dueRupees: data.metrics.pendingPayoutsTotal,
        dueMembers: data.dueMemberCount,
        isTa: isTa,
      ),
      gap20,
      _ActiveOrdersSection(
        orders: data.activeOrders,
        behindOrderIds: data.behindOrderIds,
        now: data.now,
        isTa: isTa,
      ),
      gap20,
      _QuickActions(
        isTa: isTa,
        scale: scale,
        firstActiveOrderId: data.activeOrders.isNotEmpty
            ? data.activeOrders.first.id
            : null,
      ),
      gap20,
      _RecentActivitySection(
        items: data.recentActivity,
        now: data.now,
        isTa: isTa,
      ),
    ];
  }

  static String _buildSpokenSummary(
    _LeaderHomeViewData? data, {
    required bool isTa,
  }) {
    if (data == null) return isTa ? 'குரல்வி முகப்பு' : 'Kuralvi Leader Home';
    final due = data.metrics.pendingPayoutsTotal;
    final orders = data.metrics.activeOrderCount;
    final top = data.alerts.isEmpty ? null : data.alerts.first;
    if (isTa) {
      final help = top == null
          ? 'அனைத்தும் சரியாக உள்ளது. '
          : '${_firstName(top.alert.memberName)} '
                '${top.alert.behindUnits} ${top.order.unit} '
                'பின்தங்கியுள்ளார். ';
      return '$help$due ரூபாய் ${data.dueMemberCount} உறுப்பினர்களுக்கு '
          'கொடுக்க வேண்டும். $orders ஆர்டர்கள் செயலில் உள்ளன.';
    }
    final help = top == null
        ? 'Everything is on track. '
        : '${_firstName(top.alert.memberName)} needs help with '
              '${top.alert.behindUnits} ${top.order.unit}. ';
    final owe = due > 0
        ? 'You owe ${data.dueMemberCount} members ${_rupeesSpoken(due)}. '
        : 'All members are paid. ';
    return '$help$owe$orders orders are active.';
  }
}

String _rupeesSpoken(int amount) {
  final formatted = formatInr(amount).replaceFirst('₹', '');
  return '$formatted rupees';
}

String _firstName(String fullName) {
  final parts = fullName.trim().split(RegExp(r'\s+'));
  return parts.isEmpty || parts.first.isEmpty ? fullName : parts.first;
}

class _GreetingHeader extends StatelessWidget {
  const _GreetingHeader({
    required this.data,
    required this.isTa,
    required this.isOperator,
    required this.scale,
  });

  final _LeaderHomeViewData data;
  final bool isTa;
  final bool isOperator;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final greetingText = isTa
        ? 'வணக்கம், ${data.leaderFirstName}! 👋'
        : 'Vanakkam, ${data.leaderFirstName}! 👋';
    final villageLine = isOperator
        ? (isTa
              ? '${data.shg.village} (படிக்க மட்டும்)'
              : '${data.shg.village} (Read-only)')
        : '${data.shg.village}, Tamil Nadu';

    return Padding(
      key: const Key('l01_greeting_card'),
      padding: const EdgeInsets.only(bottom: KuralviSpacing.s4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    greetingText,
                    style: KuralviTypography.display.copyWith(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      height: isTa ? 1.4 : 1.2,
                      color: KuralviColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  data.shg.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KuralviTypography.bodyMd.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: KuralviColors.textPrimary,
                  ),
                ),
                Text(
                  villageLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KuralviTypography.caption.copyWith(
                    fontSize: 13,
                    color: KuralviColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (scale < 1.6) ...[
            const SizedBox(width: KuralviSpacing.s12),
            Container(
              width: 104,
              height: 66,
              decoration: BoxDecoration(
                color: const Color(0xFFFFF9F0),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFEDE2CE)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/images/leader_greeting_women.png',
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MemberAvatar(name: 'Meena K', size: 28),
                      SizedBox(width: 4),
                      MemberAvatar(name: 'Lakshmi S', size: 28),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpeakAssistantHero extends StatelessWidget {
  const _SpeakAssistantHero({required this.isTa, required this.onTap});

  final bool isTa;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = isTa
        ? 'SHG உதவியாளரிடம் பேசுங்கள்'
        : 'Speak to your SHG Assistant';
    final subtitle = isTa
        ? 'ஆர்டர், வேலை, நிலவரம் கேட்க...'
        : 'Create order, assign work, check progress...';

    return Semantics(
      button: true,
      label: '$title. $subtitle',
      excludeSemantics: true,
      child: Container(
        key: const Key('l01_voice_hero_card'),
        decoration: BoxDecoration(
          color: const Color(0xFFFDF1E8),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFF4DDD0)),
          boxShadow: KuralviSpacing.cardShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: KuralviColors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF7C6BC),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE85D4A),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.mic_rounded,
                        size: 24,
                        color: KuralviColors.onPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: KuralviTypography.subtitle.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            height: isTa ? 1.35 : 1.2,
                            color: KuralviColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: KuralviTypography.caption.copyWith(
                            fontSize: 13,
                            color: KuralviColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: KuralviSpacing.s8),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8DFD6),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: Color(0xFFC84332),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PriorityMetricsBento extends StatelessWidget {
  const _PriorityMetricsBento({
    required this.data,
    required this.isTa,
    required this.isOperator,
    required this.scale,
  });

  final _LeaderHomeViewData data;
  final bool isTa;
  final bool isOperator;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final pending = data.metrics.pendingPayoutsTotal;
    final dueMembers = data.dueMemberCount;
    final pendingTitle = isTa ? 'நிலுவை பணம்' : 'Pending Payments';
    final pendingHelper = pending > 0
        ? (isTa
              ? '$dueMembers உறுப்பினர்கள் காத்திருக்கிறார்கள்'
              : '$dueMembers ${dueMembers == 1 ? 'member' : 'members'} waiting')
        : (isTa ? 'அனைவருக்கும் கொடுக்கப்பட்டது' : 'All members paid');

    final ordersChip = _CompactStatTile(
      key: const Key('l01_stat_active_orders'),
      backgroundColor: const Color(0xFFE5F3FB),
      icon: Icons.inventory_2_outlined,
      iconColor: const Color(0xFF19679B),
      label: isTa ? 'ஆர்டர்கள்' : 'Active orders',
      value: '${data.metrics.activeOrderCount}',
      onTap: () => context.go('/l/orders'),
    );
    final membersChip = _CompactStatTile(
      key: const Key('l01_stat_members'),
      backgroundColor: const Color(0xFFE9F7EC),
      icon: Icons.group_outlined,
      iconColor: const Color(0xFF1E7A47),
      label: isTa ? 'உறுப்பினர்கள்' : 'Total members',
      value: '${data.metrics.memberCount}',
      onTap: () => context.go('/l/group'),
    );
    final revenueChip = _CompactStatTile(
      key: const Key('l01_stat_revenue'),
      backgroundColor: const Color(0xFFEEF5F1),
      icon: Icons.trending_up_rounded,
      iconColor: KuralviColors.primary,
      label: isTa ? 'வருவாய்' : 'Revenue',
      value: formatInr(data.metrics.thisMonthRevenue),
      onTap: () => context.go('/l/payments?tab=ledger'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: '$pendingTitle, ${formatInr(pending)}, $pendingHelper',
          excludeSemantics: true,
          child: Material(
            key: const Key('l01_pay_members'),
            color: const Color(0xFFFCEEE9),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFF6D7CE)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => context.go('/l/payments?tab=all&filter=due'),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            pendingTitle,
                            style: KuralviTypography.caption.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: KuralviColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatInr(pending),
                              style: KuralviTypography.display.copyWith(
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                                color: pending > 0
                                    ? KuralviColors.danger
                                    : status.paidText,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pendingHelper,
                            style: KuralviTypography.caption.copyWith(
                              fontSize: 13,
                              color: KuralviColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!isOperator && pending > 0) ...[
                      const SizedBox(width: KuralviSpacing.s12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE85D4A),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isTa ? 'செலுத்து' : 'Pay',
                              style: KuralviTypography.label.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: KuralviColors.onPrimary,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: KuralviColors.onPrimary,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (scale >= 1.6) ...[
          ordersChip,
          const SizedBox(height: 10),
          membersChip,
          const SizedBox(height: 10),
          revenueChip,
        ] else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: ordersChip),
                const SizedBox(width: 10),
                Expanded(flex: 3, child: membersChip),
                const SizedBox(width: 10),
                Expanded(flex: 4, child: revenueChip),
              ],
            ),
          ),
      ],
    );
  }
}

class _CompactStatTile extends StatelessWidget {
  const _CompactStatTile({
    required this.backgroundColor,
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.onTap,
    super.key,
  });

  final Color backgroundColor;
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$label, $value',
      excludeSemantics: true,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 74),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 16, color: iconColor),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              label,
                              maxLines: 1,
                              style: KuralviTypography.caption.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: KuralviColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value,
                      style: KuralviTypography.display.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: KuralviColors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// White grouped surface (level0): hairline border, no shadow.
class _Surface extends StatelessWidget {
  const _Surface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: KuralviColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: KuralviColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    this.count,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final int? count;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KuralviSpacing.s8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Row(
                children: [
                  Flexible(
                    child: Text(title, style: KuralviTypography.subtitle),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: KuralviSpacing.s8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: status.warnContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '$count',
                        style: KuralviTypography.labelSm.copyWith(
                          fontWeight: FontWeight.w700,
                          color: status.warnText,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (actionLabel != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

class _NeedsYouSection extends StatelessWidget {
  const _NeedsYouSection({required this.alerts, required this.isTa});

  final List<_AlertEntry> alerts;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    if (alerts.isEmpty) {
      return Row(
        key: const Key('l01_all_on_track'),
        children: [
          Icon(Icons.check_circle_outline_rounded, color: status.paidText),
          const SizedBox(width: KuralviSpacing.s8),
          Expanded(
            child: Text(
              isTa
                  ? 'அனைத்தும் சரியான வேகத்தில் உள்ளன'
                  : 'Everything is on track',
              style: KuralviTypography.subtitle.copyWith(
                color: status.paidText,
              ),
            ),
          ),
        ],
      );
    }

    const maxShown = 3;
    final shown = alerts.take(maxShown).toList(growable: false);
    final extra = alerts.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: isTa ? 'உங்கள் கவனம் தேவை' : 'Needs you',
          count: alerts.length,
        ),
        Material(
          color: const Color(0xFFFFF7EA),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFF3DFC1)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < shown.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: Color(0xFFF3DFC1)),
                _AlertRow(
                  key: Key(
                    i == 0 ? 'l01_needs_you_alert' : 'l01_needs_you_alert_$i',
                  ),
                  entry: shown[i],
                  isTa: isTa,
                ),
              ],
              if (extra > 0) ...[
                const Divider(height: 1, color: Color(0xFFF3DFC1)),
                InkWell(
                  onTap: () => context.go('/l/orders'),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: KuralviSpacing.minTouchTarget,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KuralviSpacing.s16,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              isTa
                                  ? 'அனைத்து ${alerts.length} '
                                        'அறிவிப்புகளையும் பார்க்க'
                                  : 'See all ${alerts.length} alerts',
                              style: KuralviTypography.label.copyWith(
                                color: KuralviColors.primary,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: KuralviColors.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.entry, required this.isTa, super.key});

  final _AlertEntry entry;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final alert = entry.alert;
    final order = entry.order;
    final who = shortMemberName(alert.memberName);
    final product = isTa ? order.productTa : shortProductName(order.product);
    final title = isTa
        ? '$who $product ஆர்டரில் ${alert.behindUnits} ${order.unit} '
              'பின்தங்கியுள்ளார்'
        : '$who is ${alert.behindUnits} ${order.unit} behind on $product';

    final scale = MediaQuery.textScalerOf(context).scale(1);
    final iconBadge = Container(
      width: 36,
      height: 36,
      decoration: const BoxDecoration(
        color: Color(0xFFFBE6C4),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.warning_amber_rounded,
        size: 20,
        color: status.warnText,
      ),
    );
    final textBlock = Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: scale >= 1.6 ? 4 : 2,
            overflow: TextOverflow.ellipsis,
            style: KuralviTypography.subtitle.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 2),
          Text(
            alert.suggestionText,
            maxLines: scale >= 1.6 ? 4 : 2,
            overflow: TextOverflow.ellipsis,
            style: KuralviTypography.bodyMd.copyWith(
              fontSize: 13,
              color: KuralviColors.textSecondary,
            ),
          ),
        ],
      ),
    );
    final reviewButton = OutlinedButton(
      style: OutlinedButton.styleFrom(
        backgroundColor: KuralviColors.surface,
        foregroundColor: KuralviColors.primary,
        side: const BorderSide(color: Color(0xFFE5D2B5)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      onPressed: () => context.push('/l/orders/${alert.orderId}?tab=progress'),
      child: Text(isTa ? 'பார்க்க' : 'Review'),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KuralviSpacing.s16,
        14,
        KuralviSpacing.s12,
        14,
      ),
      child: scale >= 1.6
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    iconBadge,
                    const SizedBox(width: KuralviSpacing.s12),
                    textBlock,
                  ],
                ),
                const SizedBox(height: KuralviSpacing.s12),
                Align(alignment: Alignment.centerRight, child: reviewButton),
              ],
            )
          : Row(
              children: [
                iconBadge,
                const SizedBox(width: KuralviSpacing.s12),
                textBlock,
                const SizedBox(width: KuralviSpacing.s8),
                reviewButton,
              ],
            ),
    );
  }
}

class _ActiveOrdersSection extends StatelessWidget {
  const _ActiveOrdersSection({
    required this.orders,
    required this.behindOrderIds,
    required this.now,
    required this.isTa,
  });

  final List<Order> orders;
  final Set<String> behindOrderIds;
  final DateTime now;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: isTa ? 'செயலில் உள்ள ஆர்டர்கள்' : 'Active orders',
          actionLabel: isTa ? 'அனைத்தும்' : 'See all',
          onAction: () => context.go('/l/orders'),
        ),
        if (orders.isEmpty)
          _Surface(
            child: Padding(
              padding: const EdgeInsets.all(KuralviSpacing.s16),
              child: Text(
                isTa
                    ? 'செயலில் ஆர்டர் இல்லை. உதவியாளரிடம் பேசுங்கள்.'
                    : 'No active orders. Tap Speak to your SHG Assistant.',
                style: KuralviTypography.bodyMd,
              ),
            ),
          )
        else
          for (var i = 0; i < orders.length; i++) ...[
            if (i > 0) const SizedBox(height: KuralviSpacing.s12),
            _Surface(
              child: _ActiveOrderRow(
                order: orders[i],
                isBehind: behindOrderIds.contains(orders[i].id),
                now: now,
                isTa: isTa,
              ),
            ),
          ],
      ],
    );
  }
}

class _ActiveOrderRow extends StatelessWidget {
  const _ActiveOrderRow({
    required this.order,
    required this.isBehind,
    required this.now,
    required this.isTa,
  });

  final Order order;
  final bool isBehind;
  final DateTime now;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final days = daysLeft(order.deadline, now);
    final fraction = order.quantity > 0
        ? (order.totalCompleted / order.quantity).clamp(0.0, 1.0)
        : 0.0;
    final name = isTa ? order.productTa : order.product;
    final detail =
        '${order.id}, ${order.totalCompleted} of ${order.quantity} '
        '${order.unit}, ${daysLeftText(days, isTa: isTa)}';
    final behindSuffix = isBehind
        ? ', ${isTa ? 'பின்தங்கியுள்ளது' : 'behind'}'
        : '';

    return Semantics(
      button: true,
      label: '$name, $detail$behindSuffix',
      excludeSemantics: true,
      child: InkWell(
        key: Key('l01_order_${order.id}'),
        onTap: () => context.push('/l/orders/${order.id}'),
        child: Padding(
          padding: const EdgeInsets.all(KuralviSpacing.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KuralviTypography.subtitle,
                    ),
                  ),
                  if (isBehind) ...[
                    const SizedBox(width: KuralviSpacing.s8),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: StatusPill(
                          variant: StatusPillVariant.behind,
                          label: isTa ? 'பின்தங்கியது' : 'Behind',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(
                detail,
                style: KuralviTypography.bodyMd.copyWith(
                  fontSize: 13,
                  color: KuralviColors.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: KuralviSpacing.s12),
              KProgressBar(value: fraction, isBehind: isBehind),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.isTa,
    required this.scale,
    required this.firstActiveOrderId,
  });

  final bool isTa;
  final double scale;
  final String? firstActiveOrderId;

  @override
  Widget build(BuildContext context) {
    final allocateRoute = firstActiveOrderId == null
        ? '/l/orders'
        : '/l/orders/$firstActiveOrderId/allocation';

    final actions = <({Key key, IconData icon, String label, String route})>[
      (
        key: const Key('l01_qa_allocate'),
        icon: Icons.assignment_ind_outlined,
        label: isTa ? 'வேலை பிரி' : 'Assign work',
        route: allocateRoute,
      ),
      (
        key: const Key('l01_qa_payment'),
        icon: Icons.payments_outlined,
        label: isTa ? 'பணம் பதிவு' : 'Record payment',
        route: '/l/payments',
      ),
      (
        key: const Key('l01_qa_announce'),
        icon: Icons.campaign_outlined,
        label: isTa ? 'அறிவிப்பு அனுப்பு' : 'Send announcement',
        route: '/l/announce',
      ),
      (
        key: const Key('l01_qa_assist'),
        icon: Icons.edit_note_rounded,
        label: isTa ? 'உறுப்பினருக்காக பதிவு' : 'Record for a member',
        route: '/l/group/assist',
      ),
    ];

    void navigate(String route) {
      if (route.startsWith('/l/payments') || route == '/l/orders') {
        context.go(route);
      } else {
        unawaited(context.push(route));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: isTa ? 'விரைவு செயல்கள்' : 'Quick actions'),
        if (scale >= 1.6)
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _QuickActionTile(
              key: actions[i].key,
              icon: actions[i].icon,
              label: actions[i].label,
              onTap: () => navigate(actions[i].route),
            ),
          ]
        else ...[
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _QuickActionTile(
                    key: actions[0].key,
                    icon: actions[0].icon,
                    label: actions[0].label,
                    onTap: () => navigate(actions[0].route),
                  ),
                ),
                const SizedBox(width: KuralviSpacing.s12),
                Expanded(
                  child: _QuickActionTile(
                    key: actions[1].key,
                    icon: actions[1].icon,
                    label: actions[1].label,
                    onTap: () => navigate(actions[1].route),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: KuralviSpacing.s12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _QuickActionTile(
                    key: actions[2].key,
                    icon: actions[2].icon,
                    label: actions[2].label,
                    onTap: () => navigate(actions[2].route),
                  ),
                ),
                const SizedBox(width: KuralviSpacing.s12),
                Expanded(
                  child: _QuickActionTile(
                    key: actions[3].key,
                    icon: actions[3].icon,
                    label: actions[3].label,
                    onTap: () => navigate(actions[3].route),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF4F7F5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: KuralviColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    color: KuralviColors.primaryLight,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 18, color: KuralviColors.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KuralviTypography.label.copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: KuralviColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentActivitySection extends StatelessWidget {
  const _RecentActivitySection({
    required this.items,
    required this.now,
    required this.isTa,
  });

  final List<ActivityItem> items;
  final DateTime now;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: isTa ? 'சமீபத்திய செயல்பாடு' : 'Recent activity',
          actionLabel: isTa ? 'அனைத்தும்' : 'See all',
          onAction: () => context.push('/l/activity'),
        ),
        _Surface(
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _ActivityRow(item: items[i], now: now, isTa: isTa),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.item,
    required this.now,
    required this.isTa,
  });

  final ActivityItem item;
  final DateTime now;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final (icon, badgeBg, iconColor) = switch (item.kind) {
      ActivityKind.payment => (
        Icons.currency_rupee_rounded,
        const Color(0xFFE9F7EC),
        const Color(0xFF1E7A47),
      ),
      ActivityKind.progress => (
        Icons.inventory_2_outlined,
        const Color(0xFFE5F3FB),
        const Color(0xFF19679B),
      ),
      ActivityKind.orderCreated => (
        Icons.mic_none_rounded,
        const Color(0xFFFCEEE9),
        const Color(0xFFE85D4A),
      ),
      ActivityKind.allocation => (
        Icons.group_outlined,
        const Color(0xFFFFF7EA),
        KuralviColors.primary,
      ),
      ActivityKind.alert => (
        Icons.warning_amber_rounded,
        const Color(0xFFFBE6C4),
        KuralviColors.warning500,
      ),
    };

    return Padding(
      padding: const EdgeInsets.all(KuralviSpacing.s16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(width: KuralviSpacing.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KuralviTypography.body,
                ),
                Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KuralviTypography.caption,
                ),
              ],
            ),
          ),
          const SizedBox(width: KuralviSpacing.s8),
          Text(
            _relativeTime(item.occurredAt, now, isTa: isTa),
            style: KuralviTypography.caption,
          ),
        ],
      ),
    );
  }
}

String _relativeTime(DateTime occurredAt, DateTime now, {required bool isTa}) {
  final diff = now.difference(occurredAt);
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes < 1 ? 1 : diff.inMinutes;
    return isTa ? '$m நிமி' : '$m min ago';
  }
  if (diff.inHours < 24) {
    return isTa ? '${diff.inHours} மணி' : '${diff.inHours} h ago';
  }
  return isTa ? '${diff.inDays} நாள்' : '${diff.inDays} d ago';
}

class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        SkeletonRows(rows: 2, leading: false),
        SizedBox(height: KuralviSpacing.s24),
        SkeletonRows(),
        SizedBox(height: KuralviSpacing.s24),
        SkeletonRows(),
      ],
    );
  }
}

class _ErrorSurface extends StatelessWidget {
  const _ErrorSurface({required this.isTa, required this.onRetry});

  final bool isTa;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return _Surface(
      child: Padding(
        padding: const EdgeInsets.all(KuralviSpacing.s16),
        child: Column(
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 32,
              color: KuralviColors.textSecondary,
            ),
            const SizedBox(height: KuralviSpacing.s8),
            Text(
              isTa
                  ? 'உங்கள் குழுவை ஏற்ற முடியவில்லை. கீழே இழுத்து '
                        'மீண்டும் முயலுங்கள்.'
                  : "Couldn't load your group. Pull down to try again.",
              textAlign: TextAlign.center,
              style: KuralviTypography.body,
            ),
            TextButton(
              onPressed: onRetry,
              child: Text(isTa ? 'மீண்டும் முயல்' : 'Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
