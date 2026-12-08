import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/oplog/uuidv7.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/leader/shared/order_progress.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';
import 'package:kuralvi_mobile/widgets/leader_ui_chrome.dart';

/// A due payout above this many times the member's own average paid amount
/// is left out of "pay all" so the leader opens and checks it on its own.
final payoutFlagMultiplierProvider = Provider<int>((_) => 3);

enum _PaymentsTab { thisOrder, allPayments, ledger }

enum _AllPaymentsFilter { all, due, paid }

final class _OrderPayoutSummary {
  const _OrderPayoutSummary({
    required this.totalPayout,
    required this.paid,
    required this.dueNow,
    required this.remainingOnCompletion,
  });

  final int totalPayout;
  final int paid;
  final int dueNow;
  final int remainingOnCompletion;
}

final class _MemberOrderPaymentRow {
  const _MemberOrderPaymentRow({
    required this.member,
    required this.completedUnits,
    required this.amount,
    this.payment,
  });

  final Member member;
  final int completedUnits;
  final int amount;
  final Payment? payment;
}

final class _LedgerEntry {
  const _LedgerEntry({
    required this.date,
    required this.title,
    required this.subtitle,
    required this.delta,
    required this.runningBalance,
  });

  final DateTime date;
  final String title;
  final String subtitle;
  final int delta;
  final int runningBalance;
}

final class _PaymentsViewData {
  const _PaymentsViewData({
    required this.orders,
    required this.membersById,
    required this.allPayments,
    required this.pendingTotal,
    required this.dueMemberCount,
    required this.summaryByOrder,
    required this.ledgerEntries,
    required this.monthIn,
    required this.monthOut,
  });

  final List<Order> orders;
  final Map<String, Member> membersById;
  final List<Payment> allPayments;
  final int pendingTotal;
  final int dueMemberCount;
  final Map<String, _OrderPayoutSummary> summaryByOrder;
  final List<_LedgerEntry> ledgerEntries;
  final int monthIn;
  final int monthOut;
}

String _formatRupeesIndian(int amount) => formatInr(amount);

String _maskUpiId(String upiId) {
  final trimmed = upiId.trim();
  if (trimmed.isEmpty) return 'shg••@okaxis';
  final atIdx = trimmed.indexOf('@');
  if (atIdx < 0) return '$trimmed••';
  final local = trimmed.substring(0, atIdx);
  final domain = trimmed.substring(atIdx);
  final keep = math.min(5, local.length);
  return '${local.substring(0, keep)}••$domain';
}

String _shortOrderLabel(Order order) {
  final shortProduct = order.product.replaceAll(RegExp(r'\s*\([^)]*\)'), '');
  return '${order.id} – $shortProduct';
}

String _formatShortDate(DateTime dt) {
  const months = <String>[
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
  return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
}

/// Leader Payments tab: This order, All payments, and Ledger with mock UPI.
class L19PaymentsScreen extends ConsumerStatefulWidget {
  const L19PaymentsScreen({this.initialTab, this.initialFilter, super.key});

  /// Optional `?tab=` value: `order`, `all` or `ledger`.
  final String? initialTab;

  /// Optional `?filter=` value: `due`, `paid` or `all`.
  final String? initialFilter;

  @override
  ConsumerState<L19PaymentsScreen> createState() => _L19PaymentsScreenState();
}

class _L19PaymentsScreenState extends ConsumerState<L19PaymentsScreen> {
  late _PaymentsTab _tab = _tabFromQuery(widget.initialTab);
  late _AllPaymentsFilter _allFilter = _filterFromQuery(
    widget.initialFilter,
    _tab,
  );
  String? _selectedOrderId;
  DateTime? _month;
  Future<_PaymentsViewData>? _future;
  int _loadedRevision = -1;

  static _PaymentsTab _tabFromQuery(String? raw) => switch (raw) {
    'all' => _PaymentsTab.allPayments,
    'ledger' => _PaymentsTab.ledger,
    _ => _PaymentsTab.thisOrder,
  };

  static _AllPaymentsFilter _filterFromQuery(String? raw, _PaymentsTab tab) =>
      switch (raw) {
        'due' => _AllPaymentsFilter.due,
        'paid' => _AllPaymentsFilter.paid,
        'all' => _AllPaymentsFilter.all,
        _ =>
          tab == _PaymentsTab.allPayments
              ? _AllPaymentsFilter.due
              : _AllPaymentsFilter.all,
      };

  @override
  void didUpdateWidget(covariant L19PaymentsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab ||
        oldWidget.initialFilter != widget.initialFilter) {
      _tab = _tabFromQuery(widget.initialTab);
      _allFilter = _filterFromQuery(widget.initialFilter, _tab);
    }
  }

  Future<_PaymentsViewData> _load() async {
    final repo = ref.read(kuralviRepositoryProvider);
    final now = ref.read(nowProvider)();
    final orders = await repo.getOrders();
    final members = await repo.getMembers();
    final allPayments = await repo.getPayments();
    final pendingTotal = await repo.getPendingPayoutsTotal();
    final membersById = {for (final m in members) m.id: m};

    final dueMemberIds = <String>{
      for (final p in allPayments)
        if (p.status == PaymentStatus.due) p.memberId,
    };

    final summaryByOrder = <String, _OrderPayoutSummary>{};
    for (final o in orders) {
      final s = await repo.getOrderPayoutSummary(o.id);
      summaryByOrder[o.id] = _OrderPayoutSummary(
        totalPayout: s.totalPayout,
        paid: s.paid,
        dueNow: s.dueNow,
        remainingOnCompletion: s.remainingOnCompletion,
      );
    }

    // Build chronological ledger entries (money in + money out).
    final rawEvents =
        <({DateTime date, String title, String subtitle, int delta})>[];
    for (final o in orders) {
      if (o.status == KuralviOrderStatus.completed) {
        final dt = o.completedAt ?? o.deadline;
        rawEvents.add((
          date: dt,
          title: o.buyerName.isEmpty ? o.product : o.buyerName,
          subtitle: '${o.id} · ${o.product} (Buyer)',
          delta: o.buyerRevenue,
        ));
      }
    }
    for (final p in allPayments) {
      if (p.status == PaymentStatus.paid) {
        final dt = p.paidAt ?? now;
        final memberName = membersById[p.memberId]?.name ?? p.memberId;
        rawEvents.add((
          date: dt,
          title: memberName,
          subtitle: '${p.orderId} · ${p.method}',
          delta: -p.amount,
        ));
      }
    }
    rawEvents.sort((a, b) => a.date.compareTo(b.date));

    var balance = 0;
    final ledgerEntries = <_LedgerEntry>[];
    final cutoff = now.subtract(const Duration(days: 30));
    var monthIn = 0;
    var monthOut = 0;
    for (final ev in rawEvents) {
      balance += ev.delta;
      if (!ev.date.isBefore(cutoff)) {
        if (ev.delta >= 0) {
          monthIn += ev.delta;
        } else {
          monthOut += ev.delta.abs();
        }
      }
      ledgerEntries.add(
        _LedgerEntry(
          date: ev.date,
          title: ev.title,
          subtitle: ev.subtitle,
          delta: ev.delta,
          runningBalance: balance,
        ),
      );
    }

    return _PaymentsViewData(
      orders: orders,
      membersById: membersById,
      allPayments: allPayments,
      pendingTotal: pendingTotal,
      dueMemberCount: dueMemberIds.length,
      summaryByOrder: summaryByOrder,
      ledgerEntries: ledgerEntries.reversed.toList(growable: false),
      monthIn: monthIn,
      monthOut: monthOut,
    );
  }

  Future<void> _openPaySheet({
    required Order order,
    required List<Payment> paymentsToPay,
    required String recipientLabel,
    required String maskedUpi,
    required String note,
    required String firstName,
    bool payAll = false,
    bool autoStart = false,
  }) async {
    if (paymentsToPay.isEmpty) return;
    final totalAmount = paymentsToPay.fold<int>(0, (s, p) => s + p.amount);

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: KuralviColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(KuralviSpacing.radiusSheet),
        ),
      ),
      builder: (_) => _UpiPaySheet(
        recipientLabel: recipientLabel,
        maskedUpi: maskedUpi,
        amount: totalAmount,
        note: note,
        firstName: firstName,
        autoStart: autoStart,
        onExecute: () async {
          final isOnline = ref.read(onlineConnectivityProvider);
          if (!isOnline) {
            final db = ref.read(appDbProvider);
            final profile = ref.read(activeProfileProvider);
            final now = ref.read(nowProvider)();
            final queued = Set<String>.from(ref.read(queuedPaymentIdsProvider));
            for (final p in paymentsToPay) {
              queued.add(p.id);
              await db.runOpTransaction((exec) async {
                await exec.insertOpLog(
                  OpLogsCompanion.insert(
                    opId: UuidV7.generate(now: now),
                    deviceId: 'local_device',
                    profileId: profile.id,
                    entity: 'payment',
                    entityId: p.id,
                    baseVersion: 1,
                    opType: 'upi_payout',
                    payloadJson: jsonEncode(<String, Object?>{
                      'orderId': p.orderId,
                      'memberId': p.memberId,
                      'amount': p.amount,
                    }),
                    createdAt: now.toUtc().millisecondsSinceEpoch,
                    state: 'queued',
                  ),
                );
              });
            }
            ref.read(queuedPaymentIdsProvider.notifier).state = queued;
            ref.read(dataRevisionProvider.notifier).state += 1;
            return false;
          }

          final repo = ref.read(kuralviRepositoryProvider);
          if (payAll) {
            await repo.payAllDue(order.id);
          } else {
            for (final p in paymentsToPay) {
              await repo.markPaid(p.id);
            }
          }
          ref.read(dataRevisionProvider.notifier).state += 1;
          return true;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final revision = ref.watch(dataRevisionProvider);
    final queuedIds = ref.watch(queuedPaymentIdsProvider);
    if (_future == null || revision != _loadedRevision) {
      _loadedRevision = revision;
      _future = _load();
    }

    return FutureBuilder<_PaymentsViewData>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final orders = data?.orders ?? const <Order>[];
        final pendingTotal = data?.pendingTotal ?? 0;
        final dueMembers = data?.dueMemberCount ?? 0;

        Order? selectedOrder;
        if (orders.isNotEmpty) {
          selectedOrder = orders.firstWhere(
            (o) => o.id == _selectedOrderId,
            orElse: () => orders.first,
          );
        }

        final selectedPaid = selectedOrder == null
            ? 0
            : (data?.summaryByOrder[selectedOrder.id]?.paid ?? 0);
        final spoken = selectedOrder == null
            ? 'No payments yet'
            : 'You owe $dueMembers members '
                  '${_spokenRupees(pendingTotal)}. '
                  '${_spokenRupees(selectedPaid)} paid for '
                  '${shortProductName(selectedOrder.product)}.';

        return KuralviPageScaffold(
          title: 'Payments',
          spokenSummary: spoken,
          isTabRoot: true,
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KuralviSpacing.screenPadding,
                  KuralviSpacing.s8,
                  KuralviSpacing.screenPadding,
                  0,
                ),
                child: KuralviUnderlineTabs<_PaymentsTab>(
                  selected: _tab,
                  onChanged: (t) => setState(() => _tab = t),
                  items: const [
                    KuralviUnderlineTabItem(
                      value: _PaymentsTab.thisOrder,
                      label: 'This order',
                    ),
                    KuralviUnderlineTabItem(
                      value: _PaymentsTab.allPayments,
                      label: 'All payments',
                    ),
                    KuralviUnderlineTabItem(
                      value: _PaymentsTab.ledger,
                      label: 'Ledger',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  color: KuralviColors.primary,
                  onRefresh: () async {
                    setState(() => _future = _load());
                    await _future;
                  },
                  child: data == null
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: kuralviScreenPadding(context),
                          children: [
                            if (snapshot.hasError)
                              const EmptyState(
                                icon: Icons.cloud_off_rounded,
                                title: "Couldn't load payments",
                                hint: 'Pull down to try again.',
                              )
                            else
                              const SkeletonRows(rows: 4),
                          ],
                        )
                      : switch (_tab) {
                          _PaymentsTab.thisOrder => _buildThisOrderTab(
                            data: data,
                            selectedOrder: selectedOrder,
                            queuedIds: queuedIds,
                          ),
                          _PaymentsTab.allPayments => _buildAllPaymentsTab(
                            data: data,
                            queuedIds: queuedIds,
                          ),
                          _PaymentsTab.ledger => _buildLedgerTab(data: data),
                        },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmPayAll(
    Order order,
    List<Payment> due,
    int amount, {
    required bool payAll,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('l19_pay_all_dialog'),
        title: Text(
          'Pay ${_formatRupeesIndian(amount)} to '
          '${due.length} ${due.length == 1 ? 'member' : 'members'} by UPI?',
        ),
        content: const Text('Simulated UPI. No real money moves.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('l19_pay_all_confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Pay'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _openPaySheet(
      order: order,
      paymentsToPay: due,
      recipientLabel: '${due.length} members, ${order.id}',
      maskedUpi: 'batch••@okaxis',
      note: '${order.product}, all due',
      firstName: '${due.length} members',
      payAll: payAll,
      autoStart: true,
    );
  }

  Widget _buildThisOrderTab({
    required _PaymentsViewData data,
    required Order? selectedOrder,
    required Set<String> queuedIds,
  }) {
    if (selectedOrder == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: kuralviScreenPadding(context),
        children: const [
          EmptyState(
            icon: Icons.account_balance_wallet_outlined,
            title: 'No orders yet',
            hint: 'Create an order to view member payouts.',
          ),
        ],
      );
    }

    final status = KuralviStatus.of(context);
    final summary =
        data.summaryByOrder[selectedOrder.id] ??
        const _OrderPayoutSummary(
          totalPayout: 0,
          paid: 0,
          dueNow: 0,
          remainingOnCompletion: 0,
        );
    final orderPayments = data.allPayments
        .where((p) => p.orderId == selectedOrder.id)
        .toList(growable: false);

    // One row per allocated member (allocation order), due rows first.
    final rows = <_MemberOrderPaymentRow>[];
    final seenMemberIds = <String>{};
    for (final alloc in selectedOrder.allocations) {
      seenMemberIds.add(alloc.memberId);
      final member = data.membersById[alloc.memberId];
      if (member == null) continue;
      final memberPays = orderPayments
          .where((p) => p.memberId == alloc.memberId)
          .toList(growable: false);
      Payment? preferred;
      for (final p in memberPays) {
        if (p.status == PaymentStatus.due) {
          preferred = p;
          break;
        }
      }
      preferred ??= memberPays.isNotEmpty ? memberPays.first : null;
      final amount = memberPays.fold<int>(0, (s, p) => s + p.amount);
      rows.add(
        _MemberOrderPaymentRow(
          member: member,
          completedUnits: alloc.completed,
          amount: amount,
          payment: preferred,
        ),
      );
    }
    for (final p in orderPayments) {
      if (seenMemberIds.contains(p.memberId)) continue;
      final member = data.membersById[p.memberId];
      if (member == null) continue;
      rows.add(
        _MemberOrderPaymentRow(
          member: member,
          completedUnits: 0,
          amount: p.amount,
          payment: p,
        ),
      );
    }
    bool isDue(_MemberOrderPaymentRow r) =>
        r.payment?.status == PaymentStatus.due;
    final sortedRows = [...rows.where(isDue), ...rows.where((r) => !isDue(r))];

    final allDue = orderPayments
        .where(
          (p) => p.status == PaymentStatus.due && !queuedIds.contains(p.id),
        )
        .toList(growable: false);
    // Deterministic check: unusually large payouts are never bulk-paid.
    final split = splitNormalAndFlaggedPayouts(
      due: [
        for (final p in allDue)
          (id: p.id, memberId: p.memberId, amount: p.amount),
      ],
      paidHistory: [
        for (final p in data.allPayments)
          if (p.status == PaymentStatus.paid)
            (memberId: p.memberId, amount: p.amount),
      ],
      multiplier: ref.watch(payoutFlagMultiplierProvider),
    );
    final flaggedIds = {for (final f in split.flagged) f.id};
    final duePayments = allDue
        .where((p) => !flaggedIds.contains(p.id))
        .toList(growable: false);
    final flaggedPayments = allDue
        .where((p) => flaggedIds.contains(p.id))
        .toList(growable: false);
    final dueButtonAmount = duePayments.fold<int>(0, (s, p) => s + p.amount);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: kuralviScreenPadding(context),
      children: [
        // The field keeps a single line, so cap its text scale at 130%.
        MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: MediaQuery.textScalerOf(
              context,
            ).clamp(maxScaleFactor: 1.3),
          ),
          child: DropdownMenu<String>(
            key: const Key('l19_order_dropdown'),
            expandedInsets: EdgeInsets.zero,
            leadingIcon: const Icon(Icons.shopping_bag_outlined),
            initialSelection: selectedOrder.id,
            requestFocusOnTap: false,
            dropdownMenuEntries: [
              for (final o in data.orders)
                DropdownMenuEntry<String>(
                  value: o.id,
                  label: _shortOrderLabel(o),
                ),
            ],
            onSelected: (id) {
              if (id != null) setState(() => _selectedOrderId = id);
            },
          ),
        ),
        const SizedBox(height: KuralviSpacing.s16),
        Material(
          key: const Key('l19_summary_card'),
          color: const Color(0xFFEEF6F2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFD6E7DF)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(KuralviSpacing.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SummaryAmountRow(
                  label: 'Total payout',
                  amount: summary.totalPayout,
                  valueColor: KuralviColors.textPrimary,
                ),
                _SummaryAmountRow(
                  label: 'Paid',
                  amount: summary.paid,
                  valueColor: status.paidText,
                ),
                // The key number: what the leader owes right now.
                _SummaryAmountRow(
                  label: 'Due now',
                  amount: summary.dueNow,
                  valueColor: summary.dueNow > 0
                      ? status.oweText
                      : KuralviColors.textPrimary,
                  emphasis: true,
                ),
                _SummaryAmountRow(
                  label: 'On completion',
                  amount: summary.remainingOnCompletion,
                  valueColor: KuralviColors.textSecondary,
                ),
                const SizedBox(height: KuralviSpacing.s12),
                _StackedPayoutBar(summary: summary),
                const SizedBox(height: KuralviSpacing.s16),
                FilledButton.icon(
                  key: const Key('l19_pay_all_due_btn'),
                  onPressed: duePayments.isEmpty
                      ? null
                      : () => unawaited(
                          _confirmPayAll(
                            selectedOrder,
                            duePayments,
                            dueButtonAmount,
                            payAll: flaggedPayments.isEmpty,
                          ),
                        ),
                  icon: const Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 20,
                  ),
                  label: Text(
                    flaggedPayments.isEmpty
                        ? 'Pay all due, ${_formatRupeesIndian(dueButtonAmount)}'
                        : 'Pay all usual, '
                              '${_formatRupeesIndian(dueButtonAmount)}',
                  ),
                ),
                if (flaggedPayments.isNotEmpty) ...[
                  const SizedBox(height: KuralviSpacing.s12),
                  _FlaggedPayoutsBox(
                    payments: flaggedPayments,
                    membersById: data.membersById,
                    multiplier: ref.watch(payoutFlagMultiplierProvider),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: KuralviSpacing.s24),
        const Text('Members', style: KuralviTypography.subtitle),
        const SizedBox(height: KuralviSpacing.s8),
        _GroupedSurface(
          children: [
            for (final row in sortedRows)
              _buildMemberPaymentRow(
                order: selectedOrder,
                row: row,
                isQueued:
                    row.payment != null && queuedIds.contains(row.payment!.id),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMemberPaymentRow({
    required Order order,
    required _MemberOrderPaymentRow row,
    required bool isQueued,
  }) {
    final p = row.payment;
    final shortName = shortMemberName(row.member.name);
    return _PaymentRow(
      key: Key('l19_row_${row.member.id}'),
      name: row.member.name,
      detail: '${row.completedUnits} ${order.unit} done',
      amount: row.amount,
      state: isQueued
          ? _RowState.queued
          : (p == null
                ? _RowState.later
                : (p.status == PaymentStatus.paid
                      ? _RowState.paid
                      : _RowState.due)),
      payKey: Key('l19_pay_now_${row.member.id}'),
      paidKey: Key('l19_paid_${row.member.id}'),
      onPaidTap: p == null
          ? null
          : () {
              final dateStr = p.paidAt != null
                  ? _formatShortDate(p.paidAt!)
                  : 'recently';
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Paid on $dateStr (${p.method})')),
              );
            },
      onPay: p == null
          ? null
          : () => unawaited(
              _openPaySheet(
                order: order,
                paymentsToPay: [p],
                recipientLabel: row.member.name,
                maskedUpi: _maskUpiId(row.member.upiId),
                note: '${order.product}, ${row.completedUnits} ${order.unit}',
                firstName: shortName,
              ),
            ),
    );
  }

  Widget _buildAllPaymentsTab({
    required _PaymentsViewData data,
    required Set<String> queuedIds,
  }) {
    final orderById = {for (final o in data.orders) o.id: o};
    final dueAll = data.allPayments
        .where((p) => p.status == PaymentStatus.due)
        .toList(growable: false);
    final paidAll =
        data.allPayments
            .where((p) => p.status == PaymentStatus.paid)
            .toList(growable: false)
          ..sort((a, b) {
            final ad = a.paidAt ?? DateTime(2000);
            final bd = b.paidAt ?? DateTime(2000);
            return bd.compareTo(ad);
          });

    final showDue = _allFilter != _AllPaymentsFilter.paid;
    final showPaid = _allFilter != _AllPaymentsFilter.due;

    Widget rowFor(Payment p) {
      final member = data.membersById[p.memberId];
      final order = orderById[p.orderId];
      final memberName = member?.name ?? p.memberId;
      final isQueued = queuedIds.contains(p.id);
      final product = order == null ? '' : shortProductName(order.product);
      return _PaymentRow(
        key: Key('l19_all_${p.id}'),
        name: memberName,
        detail: '${p.orderId}, $product',
        amount: p.amount,
        state: isQueued
            ? _RowState.queued
            : (p.status == PaymentStatus.paid ? _RowState.paid : _RowState.due),
        onPay: order == null || member == null
            ? null
            : () => unawaited(
                _openPaySheet(
                  order: order,
                  paymentsToPay: [p],
                  recipientLabel: member.name,
                  maskedUpi: _maskUpiId(member.upiId),
                  note: order.product,
                  firstName: shortMemberName(member.name),
                ),
              ),
      );
    }

    final empty =
        (!showDue || dueAll.isEmpty) && (!showPaid || paidAll.isEmpty);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: kuralviScreenPadding(context),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final entry in <(_AllPaymentsFilter, String, int)>[
                (_AllPaymentsFilter.due, 'Due', dueAll.length),
                (_AllPaymentsFilter.paid, 'Paid', paidAll.length),
                (_AllPaymentsFilter.all, 'All', data.allPayments.length),
              ]) ...[
                FilterChip(
                  key: Key('l19_filter_${entry.$1.name}'),
                  selected: _allFilter == entry.$1,
                  label: Text('${entry.$2} ${entry.$3}'),
                  onSelected: (_) => setState(() => _allFilter = entry.$1),
                ),
                const SizedBox(width: KuralviSpacing.s8),
              ],
            ],
          ),
        ),
        const SizedBox(height: KuralviSpacing.s16),
        if (empty)
          const EmptyState(
            icon: Icons.payments_outlined,
            title: 'No matching payments',
            hint: 'Try another filter.',
          )
        else ...[
          if (showDue && dueAll.isNotEmpty) ...[
            const Text('Waiting to be paid', style: KuralviTypography.subtitle),
            const SizedBox(height: KuralviSpacing.s8),
            _GroupedSurface(children: [for (final p in dueAll) rowFor(p)]),
            const SizedBox(height: KuralviSpacing.s24),
          ],
          if (showPaid && paidAll.isNotEmpty) ...[
            const Text('Paid', style: KuralviTypography.subtitle),
            const SizedBox(height: KuralviSpacing.s8),
            _GroupedSurface(children: [for (final p in paidAll) rowFor(p)]),
          ],
        ],
      ],
    );
  }

  static const List<String> _monthNames = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static String _dayHeader(DateTime d, DateTime now) {
    const short = <String>[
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
    final base = '${d.day} ${short[d.month - 1]}';
    return d.year == now.year ? base : '$base ${d.year}';
  }

  Widget _buildLedgerTab({required _PaymentsViewData data}) {
    final status = KuralviStatus.of(context);
    final now = ref.read(nowProvider)();
    final month = _month ?? DateTime(now.year, now.month);
    bool inMonth(DateTime d) => d.year == month.year && d.month == month.month;
    final entries = data.ledgerEntries
        .where((e) => inMonth(e.date))
        .toList(growable: false);
    final moneyIn = entries
        .where((e) => e.delta > 0)
        .fold<int>(0, (s, e) => s + e.delta);
    final moneyOut = entries
        .where((e) => e.delta < 0)
        .fold<int>(0, (s, e) => s - e.delta);
    final net = moneyIn - moneyOut;
    final isCurrentMonth = month.year == now.year && month.month == now.month;

    // Group by day, newest first (ledgerEntries is already newest first).
    final groups = <DateTime, List<_LedgerEntry>>{};
    for (final e in entries) {
      final day = DateTime(e.date.year, e.date.month, e.date.day);
      groups.putIfAbsent(day, () => <_LedgerEntry>[]).add(e);
    }

    TextStyle money(Color c, {FontWeight w = FontWeight.w600}) =>
        KuralviTypography.subtitle.copyWith(
          color: c,
          fontWeight: w,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        );

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: kuralviScreenPadding(context),
      children: [
        SectionCard(
          key: const Key('l19_ledger_month_card'),
          elevated: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    key: const Key('l19_month_prev'),
                    tooltip: 'Previous month',
                    onPressed: () => setState(
                      () => _month = DateTime(month.year, month.month - 1),
                    ),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${_monthNames[month.month - 1]} ${month.year}',
                        style: KuralviTypography.subtitle,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('l19_month_next'),
                    tooltip: 'Next month',
                    onPressed: isCurrentMonth
                        ? null
                        : () => setState(
                            () =>
                                _month = DateTime(month.year, month.month + 1),
                          ),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              _LabelValueRow(
                label: 'Money in',
                value: '+${_formatRupeesIndian(moneyIn)}',
                style: money(status.paidText),
              ),
              // Spending is normal, so money out is ink, not red.
              _LabelValueRow(
                label: 'Money out',
                value: '−${_formatRupeesIndian(moneyOut)}',
                style: money(KuralviColors.textPrimary),
              ),
              const Divider(),
              _LabelValueRow(
                label: 'Net',
                value:
                    '${net < 0 ? '−' : ''}'
                    '${_formatRupeesIndian(net.abs())}',
                style: money(KuralviColors.textPrimary, w: FontWeight.w700),
              ),
            ],
          ),
        ),
        const SizedBox(height: KuralviSpacing.s24),
        if (entries.isEmpty)
          EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'No entries in ${_monthNames[month.month - 1]}',
            hint: 'Payments and buyer income appear here.',
          )
        else
          for (final day in groups.keys) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: KuralviSpacing.s8),
              child: Semantics(
                header: true,
                child: Text(
                  _dayHeader(day, now),
                  style: KuralviTypography.bodyMd,
                ),
              ),
            ),
            _GroupedSurface(
              children: [
                for (final entry in groups[day]!) _LedgerRow(entry: entry),
              ],
            ),
            const SizedBox(height: KuralviSpacing.s16),
          ],
      ],
    );
  }
}

String _spokenRupees(int amount) =>
    '${_formatRupeesIndian(amount).replaceFirst('₹', '')} rupees';

/// White grouped surface: rows separated by hairline dividers.
class _GroupedSurface extends StatelessWidget {
  const _GroupedSurface({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: KuralviColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KuralviSpacing.radiusCard),
        side: const BorderSide(color: KuralviColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 72),
            children[i],
          ],
        ],
      ),
    );
  }
}

enum _RowState { due, paid, queued, later }

/// One member payment row: avatar, name, detail, amount and exactly one
/// status cue (a tonal Pay button, or Paid with one tick).
class _PaymentRow extends StatelessWidget {
  const _PaymentRow({
    required this.name,
    required this.detail,
    required this.amount,
    required this.state,
    this.onPay,
    this.onPaidTap,
    this.payKey,
    this.paidKey,
    super.key,
  });

  final String name;
  final String detail;
  final int amount;
  final _RowState state;
  final VoidCallback? onPay;
  final VoidCallback? onPaidTap;
  final Key? payKey;
  final Key? paidKey;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final statusText = switch (state) {
      _RowState.due => 'waiting to be paid',
      _RowState.paid => 'paid',
      _RowState.queued => 'will pay when online',
      _RowState.later => 'on completion',
    };

    final Widget statusWidget = switch (state) {
      _RowState.due => FilledButton.tonal(
        key: payKey,
        onPressed: onPay,
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 40),
          padding: const EdgeInsets.symmetric(horizontal: KuralviSpacing.s16),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        child: const Text('Pay'),
      ),
      _RowState.paid => InkWell(
        key: paidKey,
        onTap: onPaidTap,
        borderRadius: BorderRadius.circular(KuralviSpacing.radiusInput),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_rounded, size: 18, color: status.paidText),
              const SizedBox(width: KuralviSpacing.s4),
              Text(
                'Paid',
                style: KuralviTypography.label.copyWith(color: status.paidText),
              ),
            ],
          ),
        ),
      ),
      _RowState.queued => Text(
        'Will pay when online',
        textAlign: TextAlign.end,
        style: KuralviTypography.labelSm.copyWith(color: status.warnText),
      ),
      _RowState.later => const Text(
        'On completion',
        style: KuralviTypography.caption,
      ),
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KuralviSpacing.s16,
          vertical: KuralviSpacing.s8,
        ),
        child: Row(
          children: [
            MemberAvatar(name: name),
            const SizedBox(width: KuralviSpacing.s12),
            Expanded(
              child: Semantics(
                label: '$name, ${_spokenRupees(amount)}, $statusText. $detail',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KuralviTypography.subtitle,
                    ),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KuralviTypography.bodyMd,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: KuralviSpacing.s8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 132),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      _formatRupeesIndian(amount),
                      style: KuralviTypography.subtitle.copyWith(
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: KuralviSpacing.s4),
                  statusWidget,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({required this.entry});

  final _LedgerEntry entry;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final isIn = entry.delta >= 0;
    final detail = entry.subtitle
        .replaceAll(' · ', ', ')
        .replaceAll(' (Buyer)', '');
    final sign = isIn ? '+' : '−';
    return Semantics(
      label:
          '${entry.title}, ${isIn ? 'money in' : 'money out'} '
          '${_spokenRupees(entry.delta.abs())}, balance '
          '${_spokenRupees(entry.runningBalance)}. $detail',
      excludeSemantics: true,
      child: Padding(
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
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(entry.title, style: KuralviTypography.subtitle),
                      if (isIn)
                        Text(
                          'Buyer',
                          style: KuralviTypography.labelSm.copyWith(
                            color: status.paidText,
                          ),
                        ),
                    ],
                  ),
                  Text(detail, style: KuralviTypography.caption),
                ],
              ),
            ),
            const SizedBox(width: KuralviSpacing.s8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '$sign${_formatRupeesIndian(entry.delta.abs())}',
                  style: KuralviTypography.subtitle.copyWith(
                    color: isIn ? status.paidText : KuralviColors.textPrimary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                Text(
                  'Balance ${_formatRupeesIndian(entry.runningBalance)}',
                  style: KuralviTypography.caption.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LabelValueRow extends StatelessWidget {
  const _LabelValueRow({
    required this.label,
    required this.value,
    required this.style,
  });

  final String label;
  final String value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KuralviSpacing.s4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: KuralviTypography.body)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

class _SummaryAmountRow extends StatelessWidget {
  const _SummaryAmountRow({
    required this.label,
    required this.amount,
    required this.valueColor,
    this.emphasis = false,
  });

  final String label;
  final int amount;
  final Color valueColor;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KuralviSpacing.s4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: emphasis
                  ? KuralviTypography.subtitle
                  : KuralviTypography.body,
            ),
          ),
          AnimatedSwitcher(
            duration: KuralviSpacing.effectiveDuration(
              context,
              KuralviSpacing.motionShort,
            ),
            child: Text(
              _formatRupeesIndian(amount),
              key: ValueKey<int>(amount),
              style:
                  (emphasis
                          ? KuralviTypography.display.copyWith(fontSize: 22)
                          : KuralviTypography.subtitle)
                      .copyWith(
                        color: valueColor,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 10dp stacked bar (paid | due | remaining) with a text legend so colour is
/// never the only cue.
class _StackedPayoutBar extends StatelessWidget {
  const _StackedPayoutBar({required this.summary});

  final _OrderPayoutSummary summary;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final total = summary.totalPayout;
    final paidFlex = math.max(0, summary.paid);
    final dueFlex = math.max(0, summary.dueNow);
    final remFlex = math.max(0, summary.remainingOnCompletion);
    final dueColor = status.oweText.withValues(alpha: 0.7);

    Widget legend(Color c, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: c,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: KuralviSpacing.s4),
        Flexible(child: Text(text, style: KuralviTypography.caption)),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (total <= 0)
          const KProgressBar(value: 0, height: 10)
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(KuralviSpacing.radiusPill),
            child: ColoredBox(
              color: KuralviColors.border,
              child: SizedBox(
                height: 10,
                child: Row(
                  children: [
                    if (paidFlex > 0)
                      Expanded(
                        flex: paidFlex,
                        child: ColoredBox(color: status.paidText),
                      ),
                    if (dueFlex > 0)
                      Expanded(
                        flex: dueFlex,
                        child: ColoredBox(color: dueColor),
                      ),
                    if (remFlex > 0)
                      Expanded(flex: remFlex, child: const SizedBox.shrink()),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: KuralviSpacing.s8),
        Wrap(
          spacing: KuralviSpacing.s16,
          runSpacing: KuralviSpacing.s4,
          children: [
            legend(status.paidText, 'Paid'),
            legend(dueColor, 'Due now'),
            legend(KuralviColors.border, 'On completion'),
          ],
        ),
      ],
    );
  }
}

enum _UpiStep { confirm, processing, success }

class _UpiPaySheet extends StatefulWidget {
  const _UpiPaySheet({
    required this.recipientLabel,
    required this.maskedUpi,
    required this.amount,
    required this.note,
    required this.firstName,
    required this.onExecute,
    this.autoStart = false,
  });

  final String recipientLabel;
  final String maskedUpi;
  final int amount;
  final String note;

  /// Short name used in the success line, for example "Lakshmi S.".
  final String firstName;
  final bool autoStart;
  final Future<bool> Function() onExecute;

  @override
  State<_UpiPaySheet> createState() => _UpiPaySheetState();
}

class _UpiPaySheetState extends State<_UpiPaySheet> {
  _UpiStep _step = _UpiStep.confirm;
  late final String _utr =
      'KRV2612${1000 + DateTime.now().millisecond * 8 % 9000}';

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_submit());
      });
    }
  }

  Future<void> _submit() async {
    setState(() => _step = _UpiStep.processing);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    final paidOnline = await widget.onExecute();
    if (!mounted) return;
    if (!paidOnline) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Queued. Will pay when online.')),
      );
      return;
    }
    // Money sent: the one heavy haptic of the payment flow.
    unawaited(HapticFeedback.heavyImpact());
    setState(() => _step = _UpiStep.success);
  }

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    final amountText = _formatRupeesIndian(widget.amount);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          key: const Key('l19_upi_sheet'),
          padding: const EdgeInsets.fromLTRB(
            KuralviSpacing.s24,
            KuralviSpacing.s8,
            KuralviSpacing.s24,
            KuralviSpacing.s24,
          ),
          child: switch (_step) {
            _UpiStep.confirm => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.recipientLabel, style: KuralviTypography.title),
                const SizedBox(height: KuralviSpacing.s4),
                Text(
                  'UPI ID ${widget.maskedUpi}',
                  style: KuralviTypography.bodyMd,
                ),
                Text(widget.note, style: KuralviTypography.bodyMd),
                const SizedBox(height: KuralviSpacing.s16),
                Text(
                  amountText,
                  style: KuralviTypography.display.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(height: KuralviSpacing.s16),
                FilledButton(
                  key: const Key('l19_upi_pay_btn'),
                  onPressed: () => unawaited(_submit()),
                  child: Text('Pay $amountText'),
                ),
                const SizedBox(height: KuralviSpacing.s8),
                const Text(
                  'Simulated UPI. No real money moves.',
                  textAlign: TextAlign.center,
                  style: KuralviTypography.caption,
                ),
              ],
            ),
            _UpiStep.processing => Padding(
              padding: const EdgeInsets.symmetric(vertical: KuralviSpacing.s24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: KuralviColors.primary),
                  const SizedBox(height: KuralviSpacing.s16),
                  Text(
                    'Sending $amountText',
                    style: KuralviTypography.subtitle,
                  ),
                ],
              ),
            ),
            _UpiStep.success => Column(
              key: const Key('l19_upi_success'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: reduce ? 1 : 0.4, end: 1),
                    duration: reduce
                        ? Duration.zero
                        : KuralviSpacing.motionLong,
                    curve: Curves.easeOutBack,
                    builder: (_, value, __) => Transform.scale(
                      scale: value,
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 64,
                        color: status.paidText,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: KuralviSpacing.s12),
                Text(
                  '$amountText sent to ${widget.firstName}',
                  textAlign: TextAlign.center,
                  style: KuralviTypography.title,
                ),
                const SizedBox(height: KuralviSpacing.s4),
                Text(
                  'Reference $_utr. Simulated UPI.',
                  textAlign: TextAlign.center,
                  style: KuralviTypography.caption,
                ),
                const SizedBox(height: KuralviSpacing.s16),
                FilledButton(
                  key: const Key('l19_upi_done_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
              ],
            ),
          },
        ),
      ),
    );
  }
}

/// Payouts held back from "pay all" because they are much larger than the
/// member's usual amount. Each is paid from its own row after a check.
class _FlaggedPayoutsBox extends StatelessWidget {
  const _FlaggedPayoutsBox({
    required this.payments,
    required this.membersById,
    required this.multiplier,
  });

  final List<Payment> payments;
  final Map<String, Member> membersById;
  final int multiplier;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('l19_flagged_box'),
      padding: const EdgeInsets.all(KuralviSpacing.s12),
      decoration: BoxDecoration(
        color: KuralviColors.cautionContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: KuralviColors.cautionBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Check first: more than $multiplier× the usual amount',
            style: KuralviTypography.label.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: KuralviSpacing.s4),
          for (final p in payments)
            Text(
              '${membersById[p.memberId]?.name ?? p.memberId}: '
              '${_formatRupeesIndian(p.amount)}. Pay from her row below.',
              style: KuralviTypography.caption,
            ),
        ],
      ),
    );
  }
}
