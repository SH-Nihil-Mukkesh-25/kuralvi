import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart' show Ok, OrderStatus, Role;
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/repositories/role_scoped_repository.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_assist.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';

final class _MemberAssignment {
  const _MemberAssignment({
    required this.orderId,
    required this.shortProduct,
    required this.unit,
    required this.assignedUnits,
    required this.completedUnits,
    required this.daysLeft,
    required this.perDayTarget,
    this.isBehind = false,
  });

  final String orderId;
  final String shortProduct;
  final String unit;
  final int assignedUnits;
  final int completedUnits;
  final int daysLeft;
  final int perDayTarget;
  final bool isBehind;

  int get remainingUnits => math.max(0, assignedUnits - completedUnits);

  double get progress =>
      assignedUnits <= 0 ? 0.0 : (completedUnits / assignedUnits).clamp(0, 1);
}

final class _MemberHomeViewData {
  const _MemberHomeViewData({
    required this.shg,
    required this.firstName,
    required this.assignments,
    required this.earnedInr,
    required this.unreadMessagesCount,
    required this.publishedLedgerId,
    required this.leaderFirstName,
    required this.leaderPhone,
    this.approverOrderId,
  });

  final Shg shg;
  final String firstName;
  final List<_MemberAssignment> assignments;
  final int earnedInr;
  final int unreadMessagesCount;
  final String? publishedLedgerId;
  final String? approverOrderId;
  final String leaderFirstName;
  final String leaderPhone;
}

/// Member Home ("M03"): calm forest brand bar, curved white sheet, 2x2 pastel
/// action grid (My Work, Report Progress, My Earnings, Messages), compact
/// utility strip, and warm SHG footer illustration.
class M03HomeScreen extends ConsumerStatefulWidget {
  const M03HomeScreen({super.key});

  @override
  ConsumerState<M03HomeScreen> createState() => _M03HomeScreenState();
}

class _M03HomeScreenState extends ConsumerState<M03HomeScreen> {
  Future<_MemberHomeViewData>? _future;
  int _loadedRevision = -1;
  String? _loadedLang;
  String? _loadedProfileId;

  Future<_MemberHomeViewData> _loadSnapshot() async {
    final profile = ref.read(activeProfileProvider);
    final repo = ref.read(kuralviRepositoryProvider);
    final db = ref.read(appDbProvider);
    final now = ref.read(nowProvider)();
    final isTa = ref.read(localeProvider).languageCode == 'ta';

    final shg = await repo.getShg();
    var leaderFirst = 'Kavitha';
    var leaderPhone = '';
    for (final m in await repo.getMembers()) {
      if (m.id == shg.leaderId || m.role == MemberRole.leader) {
        leaderFirst = _firstName(m.name);
        leaderPhone = m.phone;
        break;
      }
    }
    final dbOrders = await db.getOrdersForGroup(profile.groupId);
    final today = DateTime.utc(now.year, now.month, now.day);
    final assignments = <_MemberAssignment>[];
    final activeOrderIds = <String>{};

    if (dbOrders.isNotEmpty) {
      final scopedRepo = ref.read(roleScopedRepoProvider);
      final viewer = ActiveViewer(
        profileId: profile.id,
        groupId: profile.groupId,
        role: profile.role == Role.leader ? Role.member : profile.role,
      );
      for (final o in dbOrders) {
        if (o.status != OrderStatus.allocated.name &&
            o.status != OrderStatus.inProgress.name) {
          continue;
        }
        final allocRes = await scopedRepo.getAllocationLines(
          viewer,
          o.id,
          targetMemberId: profile.id,
        );
        final progRes = await scopedRepo.getProgressEntries(
          viewer,
          o.id,
          targetMemberId: profile.id,
        );
        if (allocRes is! Ok<List<dynamic>> || progRes is! Ok<List<dynamic>>) {
          continue;
        }
        final allocs = (allocRes as Ok<List<dynamic>>).value;
        if (allocs.isEmpty) continue;
        final maxVer = allocs
            .map((a) => (a as dynamic).allocationVersion as int)
            .reduce(math.max);
        final assigned = allocs
            .where((a) => (a as dynamic).allocationVersion == maxVer)
            .fold<int>(0, (s, a) => s + ((a as dynamic).units as int));
        if (assigned <= 0) continue;

        final done = (progRes as Ok<List<dynamic>>).value.fold<int>(
          0,
          (s, e) => s + ((e as dynamic).units as int),
        );
        final remaining = math.max(0, assigned - done);
        final parsedDue = DateTime.tryParse(o.deadline);
        final due = parsedDue != null
            ? DateTime.utc(parsedDue.year, parsedDue.month, parsedDue.day)
            : today;
        final daysLeft = math.max(1, due.difference(today).inDays);
        final perDay = remaining == 0
            ? 0
            : (remaining + daysLeft - 1) ~/ daysLeft;
        final rawProduct = isTa ? o.productNameTa : o.productName;
        assignments.add(
          _MemberAssignment(
            orderId: o.id,
            shortProduct: rawProduct.split(' (').first.trim(),
            unit: isTa ? 'பைகள்' : 'bags',
            assignedUnits: assigned,
            completedUnits: done,
            daysLeft: daysLeft,
            perDayTarget: perDay,
          ),
        );
      }
    } else {
      final activeOrders = await repo.getOrders(
        status: KuralviOrderStatus.active,
      );

      for (final order in activeOrders) {
        final alloc = order.allocations
            .where((a) => a.memberId == profile.id && a.assigned > 0)
            .firstOrNull;
        if (alloc == null) continue;
        activeOrderIds.add(order.id);
        final myAlerts = (await repo.delayAlerts(
          order.id,
        )).where((x) => x.memberId == profile.id);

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

        final rawProduct = isTa ? order.productTa : order.product;
        final shortProduct = rawProduct.split(' (').first.trim();

        assignments.add(
          _MemberAssignment(
            orderId: order.id,
            shortProduct: shortProduct,
            unit: isTa ? _unitTa(order.unit) : order.unit,
            assignedUnits: alloc.assigned,
            completedUnits: alloc.completed,
            daysLeft: daysLeft,
            perDayTarget: perDay,
            isBehind: myAlerts.isNotEmpty,
          ),
        );
      }
    }

    final payments = await repo.getPayments(memberId: profile.id);
    var earnedInr = payments
        .where(
          (p) =>
              p.status == PaymentStatus.paid &&
              activeOrderIds.contains(p.orderId),
        )
        .fold<int>(0, (sum, p) => sum + p.amount);
    if (earnedInr == 0 && activeOrderIds.isEmpty) {
      earnedInr = await repo.getMemberLifetimeEarnings(profile.id);
    }

    final messages = await repo.getMessages(profile.id);
    final unreadCount = messages
        .where((m) => !m.isRead && m.senderName != profile.name)
        .length;

    String? publishedLedgerId;
    String? approverOrderId;
    if (profile.role == Role.approver) {
      approverOrderId = dbOrders.firstOrNull?.id;
      final ledgers = await db.getLedgersForGroup(profile.groupId);
      for (final led in ledgers) {
        if (led.status == 'published') {
          publishedLedgerId = led.id;
          break;
        }
      }
    }

    return _MemberHomeViewData(
      shg: shg,
      firstName: _firstName(profile.name),
      assignments: assignments,
      earnedInr: earnedInr,
      unreadMessagesCount: unreadCount,
      publishedLedgerId: publishedLedgerId,
      approverOrderId: approverOrderId,
      leaderFirstName: leaderFirst,
      leaderPhone: leaderPhone,
    );
  }

  static String _unitTa(String unit) {
    if (unit == 'bags') return 'பைகள்';
    if (unit == 'pcs') return 'எண்ணிக்கை';
    return unit;
  }

  void _maybeSpeakFirstOpenGreeting(_MemberHomeViewData data, bool isTa) {
    final profile = ref.read(activeProfileProvider);
    final now = ref.read(nowProvider)().toLocal();
    final todayKey = '${profile.id}:${now.year}-${now.month}-${now.day}';
    final spokenSet = ref.read(firstOpenGreetingSpokenProvider);
    // Never autoplay without the member's opt-in (set in Me).
    if (!ref.read(appSettingsProvider).readHomeAloud) return;
    if (spokenSet.contains(todayKey) || data.assignments.isEmpty) return;

    final first = data.assignments.first;
    final text = isTa
        ? 'வணக்கம் ${data.firstName}. இன்று ${first.perDayTarget} '
              '${first.unit} செய்ய வேண்டும். '
              '${first.completedUnits} முடிந்தது.'
        : 'Vanakkam ${data.firstName}. About ${first.perDayTarget} '
              '${first.unit} today. ${first.completedUnits} done.';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(firstOpenGreetingSpokenProvider.notifier).state = {
        ...ref.read(firstOpenGreetingSpokenProvider),
        todayKey,
      };
      unawaited(speakUiSummary(ref, text));
    });
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(activeProfileProvider);
    final lang = ref.watch(localeProvider).languageCode;
    final isTa = lang == 'ta';
    final online = ref.watch(onlineConnectivityProvider);
    final pending = ref.watch(pendingSyncItemIdsProvider);
    final revision = ref.watch(dataRevisionProvider);
    if (_future == null ||
        revision != _loadedRevision ||
        lang != _loadedLang ||
        profile.id != _loadedProfileId) {
      _loadedRevision = revision;
      _loadedLang = lang;
      _loadedProfileId = profile.id;
      _future = _loadSnapshot();
    }

    return FutureBuilder<_MemberHomeViewData>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data != null) _maybeSpeakFirstOpenGreeting(data, isTa);

        final firstName = data?.firstName ?? _firstName(profile.name);
        final shgName = data?.shg.name ?? profile.groupName;
        final assignments = data?.assignments ?? const <_MemberAssignment>[];
        final earned = data?.earnedInr ?? 0;
        final unread = data?.unreadMessagesCount ?? 0;
        final leaderName = data?.leaderFirstName ?? 'Kavitha';
        final spoken = _buildSpokenSummary(
          firstName: firstName,
          assignments: assignments,
          earnedInr: earned,
          isTa: isTa,
        );
        final scale = MediaQuery.textScalerOf(context).scale(1);

        final workSubtitle = _workSubtitle(assignments, isTa: isTa);
        final workSpoken = assignments.isEmpty
            ? (isTa ? 'என் வேலை. இன்னும் வேலை இல்லை.' : 'My Work. No work yet.')
            : (isTa
                  ? 'என் வேலை. ${assignments.first.shortProduct}. '
                        '${assignments.first.assignedUnits} இல் '
                        '${assignments.first.completedUnits} '
                        '${assignments.first.unit} முடிந்தது.'
                  : 'My Work, ${assignments.first.completedUnits} of '
                        '${assignments.first.assignedUnits} '
                        '${assignments.first.unit}');
        final reportSpoken = isTa
            ? 'இன்றைய வேலையைச் சொல்லுங்கள்'
            : "Report Progress, tell today's work";
        final earningsSpoken = isTa
            ? 'என் வருமானம், ${spokenRupees(earned, isTa: true)}'
            : 'My Earnings, ${spokenRupees(earned, isTa: false)}';
        final messagesSubtitle = unread > 0
            ? (isTa ? '($unread புதியவை)' : '($unread new)')
            : (isTa ? 'புதியவை இல்லை' : 'No new');
        final messagesSpoken = unread > 0
            ? (isTa ? 'செய்திகள், $unread புதியவை.' : 'Messages, $unread new.')
            : (isTa
                  ? 'செய்திகள், புதியவை இல்லை.'
                  : 'Messages, no new messages.');

        final workTile = _PastelHomeTile(
          key: const Key('m03_today_details'),
          backgroundColor: memberMintBg,
          icon: Icons.shopping_bag_outlined,
          iconColor: memberMintAccent,
          title: isTa ? 'என் வேலை' : 'My Work',
          subtitle: workSubtitle,
          extra: assignments.isEmpty
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BagProgressView(
                      done: assignments.first.completedUnits,
                      total: assignments.first.assignedUnits,
                      maxIcons: 12,
                      iconSize: 18,
                      isTa: isTa,
                    ),
                    const SizedBox(height: 6),
                    WorkLightBadge(
                      light: workLightFor(
                        assigned: assignments.first.assignedUnits,
                        completed: assignments.first.completedUnits,
                        daysLeft: assignments.first.daysLeft,
                        isBehind: assignments.first.isBehind,
                      ),
                      isTa: isTa,
                    ),
                  ],
                ),
          spoken: workSpoken,
          onTap: () => unawaited(context.push('/m/work')),
          onSpeak: (t) => unawaited(speakUiSummary(ref, t)),
        );

        final reportTile = _PastelHomeTile(
          key: const Key('m03_tell_work'),
          backgroundColor: memberBlushBg,
          icon: Icons.mic_none_rounded,
          iconColor: memberBlushAccent,
          title: isTa ? 'வேலை சொல்' : 'Say my work',
          spoken: reportSpoken,
          onTap: () => unawaited(
            context.push(
              assignments.isNotEmpty
                  ? '/m/work/${assignments.first.orderId}/report?listen=1'
                  : '/m/work/report?listen=1',
            ),
          ),
          onSpeak: (t) => unawaited(speakUiSummary(ref, t)),
        );

        final earningsTile = _PastelHomeTile(
          key: const Key('m03_row_money'),
          backgroundColor: memberCreamBg,
          icon: Icons.currency_rupee_rounded,
          iconColor: memberCreamAccent,
          title: isTa ? 'என் வருமானம்' : 'My Earnings',
          subtitle: '₹${formatInr(earned)}',
          subtitleBold: true,
          extra: RupeeNotesView(rupees: earned, noteWidth: 44),
          spoken: earningsSpoken,
          onTap: () => unawaited(context.push('/m/earnings')),
          onSpeak: (t) => unawaited(speakUiSummary(ref, t)),
        );

        final messagesTile = _MessagesRow(
          key: const Key('m03_row_messages'),
          title: isTa ? 'செய்திகள்' : 'Messages',
          subtitle: messagesSubtitle,
          showUnreadDot: unread > 0,
          spoken: messagesSpoken,
          onTap: () => unawaited(context.push('/m/messages')),
        );

        return Scaffold(
          backgroundColor: KuralviColors.primary,
          bottomNavigationBar: const MemberActionBar(),
          body: Column(
            children: [
              const AssistedBanner(),
              _HomeHeader(
                avatarName: profile.name,
                isTa: isTa,
                isSpeaking: ref.watch(uiSpeakingProvider),
                onAvatar: () => unawaited(context.push('/m/me')),
                onListen: () => ref.read(uiSpeakingProvider)
                    ? unawaited(stopUiSpeech(ref))
                    : unawaited(speakUiSummary(ref, spoken)),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  child: ColoredBox(
                    color: KuralviColors.surface,
                    child: RefreshIndicator(
                      color: KuralviColors.primary,
                      onRefresh: () async {
                        setState(() => _future = _loadSnapshot());
                        await _future;
                      },
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: constraints.maxHeight,
                              ),
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      20,
                                      20,
                                      8,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Semantics(
                                          sortKey: const OrdinalSortKey(1),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment: Alignment.centerLeft,
                                                child: Text(
                                                  isTa
                                                      ? 'வணக்கம், '
                                                            '$firstName! 👋'
                                                      : 'Vanakkam, '
                                                            '$firstName! 👋',
                                                  style: KuralviTypography
                                                      .display
                                                      .copyWith(
                                                        fontSize: 24,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        height: isTa
                                                            ? 1.4
                                                            : 1.2,
                                                        color: KuralviColors
                                                            .textPrimary,
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                shgName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: memberBody16.copyWith(
                                                  color: KuralviColors
                                                      .textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(height: 18),
                                        if (snapshot.hasError)
                                          Container(
                                            padding: const EdgeInsets.all(
                                              KuralviSpacing.s16,
                                            ),
                                            decoration: BoxDecoration(
                                              color: memberCreamBg,
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                            ),
                                            child: Text(
                                              isTa
                                                  ? 'ஏற்ற முடியவில்லை. கீழே '
                                                        'இழுத்து மீண்டும் '
                                                        'முயலுங்கள்.'
                                                  : "Couldn't load. Pull down "
                                                        'to try again.',
                                              style: memberBody18,
                                            ),
                                          )
                                        else if (data == null)
                                          const SkeletonRows(
                                            rows: 2,
                                            leading: false,
                                          )
                                        else ...[
                                          workTile,
                                          const SizedBox(height: 16),
                                          if (scale < 1.6)
                                            IntrinsicHeight(
                                              child: Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: [
                                                  Expanded(child: reportTile),
                                                  const SizedBox(width: 16),
                                                  Expanded(child: earningsTile),
                                                ],
                                              ),
                                            )
                                          else ...[
                                            reportTile,
                                            const SizedBox(height: 16),
                                            earningsTile,
                                          ],
                                          const SizedBox(height: 12),
                                          messagesTile,
                                          if (assignments.isEmpty) ...[
                                            const SizedBox(height: 12),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal:
                                                        KuralviSpacing.s16,
                                                    vertical:
                                                        KuralviSpacing.s12,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: memberCreamBg,
                                                borderRadius:
                                                    BorderRadius.circular(20),
                                              ),
                                              child: Text(
                                                isTa
                                                    ? 'இன்னும் வேலை இல்லை. '
                                                          '$leaderName இங்கே '
                                                          'அனுப்புவார்.'
                                                    : 'No work yet. '
                                                          '$leaderName will '
                                                          'send it here.',
                                                key: const Key('m03_no_work'),
                                                style: memberBody16,
                                              ),
                                            ),
                                          ],
                                        ],
                                        if (data?.approverOrderId != null) ...[
                                          const SizedBox(height: 12),
                                          _ApproverQuickCard(
                                            key: const Key('m03_approver_card'),
                                            isTa: isTa,
                                            onTap: () => unawaited(
                                              context.push(
                                                '/l/orders/'
                                                '${data!.approverOrderId}'
                                                '/payout',
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 16),
                                        Wrap(
                                          alignment: WrapAlignment.spaceBetween,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            _StatusLine(
                                              isTa: isTa,
                                              waiting:
                                                  !online || pending.isNotEmpty,
                                            ),
                                            FilledButton.tonalIcon(
                                              key: const Key('m03_row_call'),
                                              style: FilledButton.styleFrom(
                                                minimumSize: const Size(0, 48),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 14,
                                                      vertical: 8,
                                                    ),
                                                backgroundColor:
                                                    KuralviColors.primaryLight,
                                                foregroundColor:
                                                    KuralviColors.primaryDark,
                                              ),
                                              onPressed: data == null
                                                  ? null
                                                  : () => unawaited(
                                                      _confirmCall(data, isTa),
                                                    ),
                                              icon: const Icon(
                                                Icons.phone_outlined,
                                                size: 20,
                                              ),
                                              label: Text(
                                                isTa
                                                    ? '$leaderName ஐ அழை'
                                                    : 'Call $leaderName',
                                                style: memberSecondary14
                                                    .copyWith(
                                                      color: KuralviColors
                                                          .primaryDark,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _workSubtitle(
    List<_MemberAssignment> assignments, {
    required bool isTa,
  }) {
    if (assignments.isEmpty) {
      return isTa ? 'வேலை இல்லை' : 'No work yet';
    }
    final first = assignments.first;
    final suffix = assignments.length > 1 ? ' +${assignments.length - 1}' : '';
    if (isTa) {
      return '(${first.completedUnits}/${first.assignedUnits} '
          '${first.unit}$suffix)';
    }
    return '(${first.completedUnits} of ${first.assignedUnits} '
        '${first.unit}$suffix)';
  }

  /// One-line confirm sheet that launches the device phone dialer (`tel:`).
  Future<void> _confirmCall(_MemberHomeViewData data, bool isTa) async {
    final phone = data.leaderPhone.trim();
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(KuralviSpacing.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isTa
                    ? '${data.leaderFirstName} ஐ அழைக்கவா?'
                    : 'Call ${data.leaderFirstName}?',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: KuralviSpacing.s8),
              Text(
                phone.isEmpty ? '-' : phone,
                key: const Key('m03_call_number'),
                style: Theme.of(ctx).textTheme.headlineSmall?.copyWith(
                  color: KuralviColors.primary,
                ),
              ),
              const SizedBox(height: KuralviSpacing.s24),
              FilledButton.icon(
                key: const Key('m03_call_confirm_btn'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                  textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: const Icon(Icons.phone_rounded, size: 24),
                label: Text(isTa ? 'அழை' : 'Call'),
              ),
              const SizedBox(height: KuralviSpacing.s8),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                ),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(isTa ? 'வேண்டாம்' : 'Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
    if ((confirmed ?? false) && phone.isNotEmpty) {
      await ref.read(phoneDialerProvider)(phone);
    }
  }

  static String _firstName(String fullName) {
    final parts = fullName.trim().split(RegExp(r'\s+'));
    return parts.isEmpty || parts.first.isEmpty ? fullName : parts.first;
  }

  static String _buildSpokenSummary({
    required String firstName,
    required List<_MemberAssignment> assignments,
    required int earnedInr,
    required bool isTa,
  }) {
    final money = spokenRupees(earnedInr, isTa: isTa);
    if (assignments.isEmpty) {
      return isTa
          ? 'வணக்கம் $firstName. இன்னும் வேலை இல்லை. $money பெற்றுள்ளீர்கள்.'
          : 'Vanakkam $firstName. No work yet. You received $money.';
    }
    final a = assignments.first;
    if (isTa) {
      return 'வணக்கம் $firstName. ${a.shortProduct}. '
          '${a.assignedUnits} இல் ${a.completedUnits} முடிந்தது. '
          '${a.daysLeft} நாள் மீதம். $money பெற்றுள்ளீர்கள்.';
    }
    return 'Vanakkam $firstName. ${a.shortProduct}. ${a.completedUnits} of '
        '${a.assignedUnits} ${a.unit} done. ${a.daysLeft} days left. '
        'You received $money.';
  }
}

/// Top forest brand bar: left avatar (-> /m/me), centered collective emblem +
/// Kuralvi wordmark, right 48dp Listen button.
class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.avatarName,
    required this.isTa,
    required this.isSpeaking,
    required this.onAvatar,
    required this.onListen,
  });

  final String avatarName;
  final bool isTa;
  final bool isSpeaking;
  final VoidCallback onAvatar;
  final VoidCallback onListen;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: KuralviColors.primary,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: Semantics(
            explicitChildNodes: true,
            child: Row(
              children: [
                Semantics(
                  sortKey: const OrdinalSortKey(3),
                  button: true,
                  label: isTa ? 'என் விவரம்' : 'Me',
                  excludeSemantics: true,
                  child: InkWell(
                    key: const Key('m03_avatar'),
                    customBorder: const CircleBorder(),
                    onTap: onAvatar,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: MemberAvatar(name: avatarName, size: 40),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: KuralviSpacing.s8),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const KuralviCollectiveMark(),
                          const SizedBox(width: KuralviSpacing.s8),
                          Text(
                            'Kuralvi',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  color: KuralviColors.onPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: KuralviSpacing.s8),
                Semantics(
                  sortKey: const OrdinalSortKey(2),
                  button: true,
                  label: isSpeaking
                      ? (isTa ? 'நிறுத்து' : 'Stop')
                      : (isTa ? 'கேளுங்கள்' : 'Listen'),
                  excludeSemantics: true,
                  child: InkWell(
                    key: const Key('m03_listen'),
                    borderRadius: BorderRadius.circular(KuralviSpacing.s12),
                    onTap: onListen,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Icon(
                          isSpeaking
                              ? Icons.stop_circle_outlined
                              : Icons.volume_up_rounded,
                          size: 26,
                          color: KuralviColors.onPrimary,
                        ),
                      ),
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

class _PastelHomeTile extends StatelessWidget {
  const _PastelHomeTile({
    required this.backgroundColor,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.spoken,
    required this.onTap,
    required this.onSpeak,
    this.subtitle,
    this.subtitleBold = false,
    this.extra,
    super.key,
  });

  final Color backgroundColor;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final bool subtitleBold;
  final Widget? extra;
  final String spoken;
  final VoidCallback onTap;
  final ValueChanged<String> onSpeak;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: spoken,
      excludeSemantics: true,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: () => onSpeak(spoken),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 120),
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 16,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: extra == null ? 42 : 30,
                          color: iconColor,
                        ),
                        SizedBox(height: extra == null ? 10 : 4),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: memberBody18.copyWith(
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: KuralviColors.textPrimary,
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            subtitle!,
                            textAlign: TextAlign.center,
                            style: subtitleBold
                                ? memberBody18.copyWith(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    height: 1.25,
                                    color: KuralviColors.textPrimary,
                                  )
                                : memberBody16.copyWith(
                                    height: 1.25,
                                    color: KuralviColors.textPrimary,
                                  ),
                          ),
                        ],
                        if (extra != null) ...[
                          const SizedBox(height: 6),
                          extra!,
                        ],
                      ],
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

/// Compact messages row under the three big tiles.
class _MessagesRow extends StatelessWidget {
  const _MessagesRow({
    required this.title,
    required this.subtitle,
    required this.showUnreadDot,
    required this.spoken,
    required this.onTap,
    super.key,
  });

  final String title;
  final String subtitle;
  final bool showUnreadDot;
  final String spoken;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: spoken,
      excludeSemantics: true,
      child: Material(
        color: memberLavenderBg,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Icon(
                    Icons.chat_bubble_outline_rounded,
                    color: memberLavenderAccent,
                    size: 26,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '$title $subtitle',
                      style: memberBody16.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (showUnreadDot)
                    Container(
                      width: 14,
                      height: 14,
                      decoration: const BoxDecoration(
                        color: memberUnreadDot,
                        shape: BoxShape.circle,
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

class _ApproverQuickCard extends StatelessWidget {
  const _ApproverQuickCard({
    required this.isTa,
    required this.onTap,
    super.key,
  });

  final bool isTa;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: KuralviColors.tintMint,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: KuralviColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KuralviSpacing.s16,
              vertical: KuralviSpacing.s12,
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.how_to_reg_outlined,
                  size: 28,
                  color: KuralviColors.primary,
                ),
                const SizedBox(width: KuralviSpacing.s12),
                Expanded(
                  child: Text(
                    isTa
                        ? 'ஒப்புதல் · பணம் வழங்க ஒப்புதல்'
                        : 'Approvals · Approve the payout',
                    style: memberBody16.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 28,
                  color: KuralviColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.isTa, required this.waiting});

  final bool isTa;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    return Row(
      key: const Key('m03_status'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          waiting ? Icons.cloud_queue_rounded : Icons.check_rounded,
          size: 18,
          color: waiting ? KuralviColors.textSecondary : status.paidText,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            waiting
                ? (isTa
                      ? 'இணையம் வந்ததும் அனுப்பப்படும்'
                      : 'Will send when online')
                : (isTa
                      ? 'இந்த போனில் சேமிக்கப்பட்டது'
                      : 'Saved on this phone'),
            style: memberSecondary14,
          ),
        ),
      ],
    );
  }
}
