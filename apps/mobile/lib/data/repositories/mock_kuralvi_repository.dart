import 'dart:convert';
import 'dart:math' as math;

import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/repositories/kuralvi_repository.dart';
import 'package:kuralvi_mobile/data/repositories/skill_inference.dart';
import 'package:kuralvi_mobile/data/repositories/snapshot_store.dart';
import 'package:kuralvi_mobile/data/seed/mullai_demo_seed.dart';

final class MockKuralviRepository implements KuralviRepository {
  MockKuralviRepository({
    DemoSnapshotStore? store,
    DateTime Function()? nowProvider,
  }) : _store = store ?? InMemorySnapshotStore(),
       _now = nowProvider ?? DateTime.now;

  final DemoSnapshotStore _store;
  final DateTime Function() _now;
  KuralviDemoSnapshot? _snapshot;

  Future<KuralviDemoSnapshot> _ensureLoaded() async {
    if (_snapshot != null) return _snapshot!;
    final raw = await _store.read();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, Object?>;
        _snapshot = KuralviDemoSnapshot.fromJson(decoded);
        return _snapshot!;
      } on Object catch (_) {
        // Corrupt local payload falls back to a clean demo seed.
      }
    }
    final seeded = MullaiDemoSeed.build(_now());
    _snapshot = seeded;
    await _persist(seeded);
    return seeded;
  }

  Future<void> _persist(KuralviDemoSnapshot snapshot) async {
    _snapshot = snapshot;
    await _store.write(
      jsonEncode(snapshot.toJson()),
      updatedAtMs: _now().millisecondsSinceEpoch,
    );
  }

  /// The whole local state, for the repository that syncs it with the server.
  Future<KuralviDemoSnapshot> loadSnapshot() => _ensureLoaded();

  Future<void> replaceSnapshot(KuralviDemoSnapshot snapshot) =>
      _persist(snapshot);

  @override
  Future<void> resetDemoData() async {
    await _store.clear();
    final seeded = MullaiDemoSeed.build(_now());
    await _persist(seeded);
  }

  @override
  Future<Shg> getShg() async => (await _ensureLoaded()).shg;

  @override
  Future<List<Member>> getMembers() async =>
      List<Member>.unmodifiable((await _ensureLoaded()).members);

  @override
  Future<List<Order>> getOrders({KuralviOrderStatus? status}) async {
    final orders = (await _ensureLoaded()).orders;
    if (status == null) return List<Order>.unmodifiable(orders);
    return orders.where((o) => o.status == status).toList(growable: false);
  }

  @override
  Future<Order?> getOrder(String id) async {
    final orders = (await _ensureLoaded()).orders;
    for (final order in orders) {
      if (order.id == id) return order;
    }
    return null;
  }

  @override
  Future<Order> createOrder(Order order) async {
    final snap = await _ensureLoaded();
    final effectiveOrder = order.id.trim().isEmpty
        ? order.copyWith(id: _nextSequentialOrderId(snap.orders))
        : order;
    final updatedOrders = [effectiveOrder, ...snap.orders];
    final activityItem = ActivityItem(
      id: 'act_order_${effectiveOrder.id}_${_now().millisecondsSinceEpoch}',
      title: '${effectiveOrder.id} created',
      subtitle:
          '${effectiveOrder.product} · '
          '${effectiveOrder.quantity} ${effectiveOrder.unit}',
      occurredAt: _now(),
      kind: ActivityKind.orderCreated,
      orderId: effectiveOrder.id,
      memberId: snap.shg.leaderId,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: updatedOrders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: snap.messages,
        activity: [activityItem, ...snap.activity],
      ),
    );
    return effectiveOrder;
  }

  String _nextSequentialOrderId(List<Order> orders) {
    final re = RegExp(r'^ORD-(\d+)$');
    var maxNum = 100;
    for (final existing in orders) {
      final m = re.firstMatch(existing.id.trim());
      if (m != null) {
        final parsed = int.tryParse(m.group(1)!);
        if (parsed != null && parsed > maxNum) {
          maxNum = parsed;
        }
      }
    }
    return 'ORD-${(maxNum + 1).toString().padLeft(4, '0')}';
  }

  @override
  Future<Order> saveAllocation(
    String orderId,
    List<Allocation> allocations,
  ) async {
    final snap = await _ensureLoaded();
    final idx = snap.orders.indexWhere((o) => o.id == orderId);
    if (idx < 0) {
      throw StateError('Order $orderId not found');
    }
    final existing = snap.orders[idx];
    final updatedOrder = existing.copyWith(
      status: existing.status == KuralviOrderStatus.draft
          ? KuralviOrderStatus.active
          : existing.status,
      allocations: List<Allocation>.unmodifiable(allocations),
    );
    final updatedOrders = [...snap.orders]..[idx] = updatedOrder;
    final now = _now();
    final activityItem = ActivityItem(
      id: 'act_alloc_${orderId}_${now.millisecondsSinceEpoch}',
      title: 'Allocation saved for $orderId',
      subtitle:
          '${allocations.length} members · ${updatedOrder.totalAssigned} '
          '${updatedOrder.unit}',
      occurredAt: now,
      kind: ActivityKind.allocation,
      orderId: orderId,
      memberId: snap.shg.leaderId,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: updatedOrders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: snap.messages,
        activity: [activityItem, ...snap.activity],
      ),
    );
    return updatedOrder;
  }

  @override
  Future<int> notifyAssignedMembers(String orderId) async {
    final snap = await _ensureLoaded();
    final order = snap.orders.where((o) => o.id == orderId).firstOrNull;
    if (order == null) return 0;
    final now = _now();
    final assigned = order.allocations
        .where((a) => a.assigned > 0)
        .toList(growable: false);
    if (assigned.isEmpty) return 0;
    final sender = snap.members
        .where((m) => m.id == snap.shg.leaderId)
        .map((m) => m.name)
        .firstOrNull;
    final messages = <Message>[
      for (final a in assigned)
        Message(
          id:
              'msg_alloc_${orderId}_${a.memberId}_'
              '${now.millisecondsSinceEpoch}',
          senderName: sender ?? 'Leader',
          recipientMemberId: a.memberId,
          body:
              'New order: ${order.product}. '
              'Your share is ${a.assigned} ${order.unit}.',
          sentAt: now,
          isRead: false,
          kind: MessageKind.direct,
        ),
    ];
    final activityItem = ActivityItem(
      id: 'act_notify_${orderId}_${now.millisecondsSinceEpoch}',
      title: '${messages.length} members notified for $orderId',
      subtitle: order.product,
      occurredAt: now,
      kind: ActivityKind.allocation,
      orderId: orderId,
      memberId: snap.shg.leaderId,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: [...messages, ...snap.messages],
        activity: [activityItem, ...snap.activity],
      ),
    );
    return messages.length;
  }

  @override
  Future<bool> cancelOrder(String orderId) async {
    final snap = await _ensureLoaded();
    final order = snap.orders.where((o) => o.id == orderId).firstOrNull;
    if (order == null || order.totalCompleted > 0) return false;
    final now = _now();
    final activityItem = ActivityItem(
      id: 'act_cancel_${orderId}_${now.millisecondsSinceEpoch}',
      title: '$orderId cancelled',
      subtitle: order.product,
      occurredAt: now,
      kind: ActivityKind.orderCreated,
      orderId: orderId,
      memberId: snap.shg.leaderId,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: [
          for (final o in snap.orders)
            if (o.id != orderId) o,
        ],
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: snap.messages,
        activity: [activityItem, ...snap.activity],
      ),
    );
    return true;
  }

  @override
  Future<ProgressReport> addProgress(
    String orderId,
    String memberId,
    int units,
    String transcript,
  ) async {
    if (units <= 0) {
      throw ArgumentError.value(units, 'units', 'Progress units must be > 0');
    }
    final snap = await _ensureLoaded();
    final orderIdx = snap.orders.indexWhere((o) => o.id == orderId);
    if (orderIdx < 0) {
      throw StateError('Order $orderId not found');
    }
    final order = snap.orders[orderIdx];
    final memberName = _memberName(snap.members, memberId);
    final now = _now();

    final allocs = [...order.allocations];
    final allocIdx = allocs.indexWhere((a) => a.memberId == memberId);
    if (allocIdx >= 0) {
      final current = allocs[allocIdx];
      allocs[allocIdx] = current.copyWith(completed: current.completed + units);
    } else {
      allocs.add(
        Allocation(memberId: memberId, assigned: units, completed: units),
      );
    }

    final totalDone = allocs.fold<int>(0, (sum, a) => sum + a.completed);
    final isNowComplete = totalDone >= order.quantity;
    final updatedOrder = order.copyWith(
      allocations: List<Allocation>.unmodifiable(allocs),
      status: isNowComplete ? KuralviOrderStatus.completed : order.status,
      completedAt: isNowComplete ? (order.completedAt ?? now) : null,
    );
    final updatedOrders = [...snap.orders]..[orderIdx] = updatedOrder;

    // Accumulate earned wages into the member's open DUE payment for this
    // order (preserving any historical PAID rows untouched).
    final earnedDelta = units * order.ratePerUnit;
    final updatedPayments = [...snap.payments];
    final dueIdx = updatedPayments.indexWhere(
      (p) =>
          p.orderId == orderId &&
          p.memberId == memberId &&
          p.status == PaymentStatus.due,
    );
    if (dueIdx >= 0) {
      final existingDue = updatedPayments[dueIdx];
      updatedPayments[dueIdx] = existingDue.copyWith(
        amount: existingDue.amount + earnedDelta,
      );
    } else {
      updatedPayments.add(
        Payment(
          id: 'pay_${orderId}_${memberId}_${now.millisecondsSinceEpoch}',
          orderId: orderId,
          memberId: memberId,
          amount: earnedDelta,
          status: PaymentStatus.due,
        ),
      );
    }

    final report = ProgressReport(
      id: 'rep_${orderId}_${memberId}_${now.millisecondsSinceEpoch}',
      orderId: orderId,
      memberId: memberId,
      units: units,
      transcript: transcript,
      reportedAt: now,
    );
    final activityItem = ActivityItem(
      id: 'act_prog_${orderId}_${memberId}_${now.millisecondsSinceEpoch}',
      title: '$memberName reported $units ${order.unit}',
      subtitle: '$orderId · ${order.product}',
      occurredAt: now,
      kind: ActivityKind.progress,
      orderId: orderId,
      memberId: memberId,
    );

    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: updatedOrders,
        progressReports: [report, ...snap.progressReports],
        payments: updatedPayments,
        messages: snap.messages,
        activity: [activityItem, ...snap.activity],
      ),
    );
    return report;
  }

  @override
  Future<List<Payment>> getPayments({String? orderId, String? memberId}) async {
    final payments = (await _ensureLoaded()).payments;
    return payments
        .where(
          (p) =>
              (orderId == null || p.orderId == orderId) &&
              (memberId == null || p.memberId == memberId),
        )
        .toList(growable: false);
  }

  @override
  Future<Payment> markPaid(String paymentId) async {
    final snap = await _ensureLoaded();
    final idx = snap.payments.indexWhere((p) => p.id == paymentId);
    if (idx < 0) {
      throw StateError('Payment $paymentId not found');
    }
    final existing = snap.payments[idx];
    if (existing.status == PaymentStatus.paid) {
      return existing;
    }
    final now = _now();
    final updated = existing.copyWith(status: PaymentStatus.paid, paidAt: now);
    final updatedPayments = [...snap.payments]..[idx] = updated;
    final memberName = _memberName(snap.members, existing.memberId);
    final activityItem = ActivityItem(
      id: 'act_pay_${existing.id}_${now.millisecondsSinceEpoch}',
      title: 'Payment ₹${existing.amount} to $memberName',
      subtitle: '${existing.orderId} · ${existing.method}',
      occurredAt: now,
      kind: ActivityKind.payment,
      orderId: existing.orderId,
      memberId: existing.memberId,
    );
    final message = Message(
      id: 'msg_pay_${existing.id}_${now.millisecondsSinceEpoch}',
      senderName: 'Kavitha R',
      recipientMemberId: existing.memberId,
      body: '₹${existing.amount} sent to your UPI.',
      sentAt: now,
      isRead: false,
      kind: MessageKind.direct,
    );

    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: updatedPayments,
        messages: [message, ...snap.messages],
        activity: [activityItem, ...snap.activity],
      ),
    );
    return updated;
  }

  @override
  Future<List<Payment>> payAllDue(String orderId) async {
    final snap = await _ensureLoaded();
    final now = _now();
    final updatedPayments = [...snap.payments];
    final newlyPaid = <Payment>[];
    final newActivity = <ActivityItem>[];
    final newMessages = <Message>[];

    for (var i = 0; i < updatedPayments.length; i++) {
      final p = updatedPayments[i];
      if (p.orderId == orderId && p.status == PaymentStatus.due) {
        final paid = p.copyWith(status: PaymentStatus.paid, paidAt: now);
        updatedPayments[i] = paid;
        newlyPaid.add(paid);
        final memberName = _memberName(snap.members, p.memberId);
        newActivity.add(
          ActivityItem(
            id: 'act_pay_${p.id}_${now.millisecondsSinceEpoch}_$i',
            title: 'Payment ₹${p.amount} to $memberName',
            subtitle: '${p.orderId} · ${p.method}',
            occurredAt: now,
            kind: ActivityKind.payment,
            orderId: p.orderId,
            memberId: p.memberId,
          ),
        );
        newMessages.add(
          Message(
            id: 'msg_pay_${p.id}_${now.millisecondsSinceEpoch}_$i',
            senderName: 'Kavitha R',
            recipientMemberId: p.memberId,
            body: '₹${p.amount} sent to your UPI.',
            sentAt: now,
            isRead: false,
            kind: MessageKind.direct,
          ),
        );
      }
    }

    if (newlyPaid.isEmpty) return const <Payment>[];
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: updatedPayments,
        messages: [...newMessages, ...snap.messages],
        activity: [...newActivity, ...snap.activity],
      ),
    );
    return List<Payment>.unmodifiable(newlyPaid);
  }

  @override
  Future<List<Message>> getMessages(String memberId) async {
    final messages = (await _ensureLoaded()).messages;
    final filtered =
        messages
            .where(
              (m) =>
                  m.recipientMemberId == null ||
                  m.recipientMemberId == memberId,
            )
            .toList(growable: false)
          ..sort((a, b) => b.sentAt.compareTo(a.sentAt));
    return filtered;
  }

  @override
  Future<List<ActivityItem>> getActivity() async {
    final activity = [...(await _ensureLoaded()).activity]
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return List<ActivityItem>.unmodifiable(activity);
  }

  @override
  Future<List<OrderDelayAlert>> delayAlerts(String orderId) async {
    final snap = await _ensureLoaded();
    Order? order;
    for (final candidate in snap.orders) {
      if (candidate.id == orderId) {
        order = candidate;
        break;
      }
    }
    if (order == null || order.status != KuralviOrderStatus.active) {
      return const <OrderDelayAlert>[];
    }
    final totalDays = order.deadline.difference(order.createdAt).inDays;
    if (totalDays <= 0) return const <OrderDelayAlert>[];
    final elapsedDays = _now()
        .difference(order.createdAt)
        .inDays
        .clamp(0, totalDays);

    final onTrack = <Allocation>[];
    final behind = <({Allocation alloc, double expected, int behindUnits})>[];
    for (final alloc in order.allocations) {
      final expected = alloc.assigned * elapsedDays / totalDays;
      if (alloc.completed < expected - 5) {
        behind.add((
          alloc: alloc,
          expected: expected,
          behindUnits: (expected - alloc.completed).round(),
        ));
      } else {
        onTrack.add(alloc);
      }
    }
    if (behind.isEmpty) return const <OrderDelayAlert>[];

    onTrack.sort((a, b) {
      final cmpPct = b.completionFraction.compareTo(a.completionFraction);
      if (cmpPct != 0) return cmpPct;
      final cmpLoad = a.assigned.compareTo(b.assigned);
      if (cmpLoad != 0) return cmpLoad;
      return b.completed.compareTo(a.completed);
    });
    final targetAlloc = onTrack.isNotEmpty ? onTrack.first : null;
    final targetName = targetAlloc == null
        ? null
        : _memberName(snap.members, targetAlloc.memberId);

    behind.sort((a, b) => b.behindUnits.compareTo(a.behindUnits));

    return [
      for (final item in behind)
        OrderDelayAlert(
          orderId: order.id,
          memberId: item.alloc.memberId,
          memberName: _memberName(snap.members, item.alloc.memberId),
          assigned: item.alloc.assigned,
          completed: item.alloc.completed,
          expectedUnits: item.expected,
          behindUnits: item.behindUnits,
          suggestedTargetMemberId: targetAlloc?.memberId,
          suggestedTargetMemberName: targetName,
          suggestedTransferUnits: item.behindUnits,
          suggestionText: targetName == null
              ? '${_memberName(snap.members, item.alloc.memberId)} is '
                    '${item.behindUnits} ${order.unit} behind.'
              : 'Move ${item.behindUnits} ${order.unit} from '
                    '${_memberName(snap.members, item.alloc.memberId)} '
                    'to $targetName',
        ),
    ];
  }

  @override
  Future<List<ProgressReport>> getProgressReports({
    String? orderId,
    String? memberId,
  }) async {
    final snap = await _ensureLoaded();
    final reports =
        snap.progressReports
            .where(
              (r) =>
                  (orderId == null || r.orderId == orderId) &&
                  (memberId == null || r.memberId == memberId),
            )
            .toList()
          ..sort((a, b) => b.reportedAt.compareTo(a.reportedAt));
    return List<ProgressReport>.unmodifiable(reports);
  }

  @override
  Future<Order> applyReassignment({
    required String orderId,
    required String fromMemberId,
    required String toMemberId,
    required int units,
  }) async {
    if (units <= 0) {
      throw ArgumentError.value(units, 'units', 'Units must be > 0');
    }
    if (fromMemberId == toMemberId) {
      throw ArgumentError('Pick two different members');
    }
    final snap = await _ensureLoaded();
    final idx = snap.orders.indexWhere((o) => o.id == orderId);
    if (idx < 0) throw StateError('Order $orderId not found');
    final order = snap.orders[idx];
    final from = order.allocations
        .where((a) => a.memberId == fromMemberId)
        .firstOrNull;
    final to = order.allocations
        .where((a) => a.memberId == toMemberId)
        .firstOrNull;
    if (from == null || to == null) {
      throw ArgumentError('Both members must already have work on $orderId');
    }
    if (units > from.remaining) {
      throw ArgumentError.value(
        units,
        'units',
        'Only ${from.remaining} unfinished ${order.unit} can move',
      );
    }
    final newFrom = from.copyWith(assigned: from.assigned - units);
    final newTo = to.copyWith(assigned: to.assigned + units);
    final updated = order.copyWith(
      allocations: List<Allocation>.unmodifiable([
        for (final a in order.allocations)
          if (a.memberId == fromMemberId)
            newFrom
          else if (a.memberId == toMemberId)
            newTo
          else
            a,
      ]),
    );
    final now = _now();
    final fromName = _memberName(snap.members, fromMemberId);
    final toName = _memberName(snap.members, toMemberId);
    final stamp = now.millisecondsSinceEpoch;
    Message note(String memberId, int share, String text) => Message(
      id: 'msg_move_${orderId}_${memberId}_$stamp',
      senderName: _memberName(snap.members, snap.shg.leaderId),
      recipientMemberId: memberId,
      body: '$text Your share of ${order.product} is now $share ${order.unit}.',
      sentAt: now,
      isRead: false,
      kind: MessageKind.direct,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: [...snap.orders]..[idx] = updated,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: [
          note(
            fromMemberId,
            newFrom.assigned,
            '$units ${order.unit} moved to $toName.',
          ),
          note(
            toMemberId,
            newTo.assigned,
            '$units ${order.unit} moved from $fromName.',
          ),
          ...snap.messages,
        ],
        activity: [
          ActivityItem(
            id: 'act_move_${orderId}_$stamp',
            title: 'Work moved: $units ${order.unit} $fromName → $toName',
            subtitle: orderId,
            occurredAt: now,
            kind: ActivityKind.allocation,
            orderId: orderId,
            memberId: snap.shg.leaderId,
          ),
          ...snap.activity,
        ],
      ),
    );
    return updated;
  }

  @override
  Future<Message> sendReminder({
    required String orderId,
    required String memberId,
  }) async {
    final snap = await _ensureLoaded();
    final order = snap.orders.where((o) => o.id == orderId).firstOrNull;
    final line = order?.allocations
        .where((a) => a.memberId == memberId)
        .firstOrNull;
    if (order == null || line == null) {
      throw StateError('No work for $memberId on $orderId');
    }
    final now = _now();
    final message = Message(
      id: 'msg_remind_${orderId}_${memberId}_${now.millisecondsSinceEpoch}',
      senderName: _memberName(snap.members, snap.shg.leaderId),
      recipientMemberId: memberId,
      body:
          'A gentle reminder for ${order.product}: '
          '${line.remaining} ${order.unit} left. '
          'Tell us your progress when you can.',
      sentAt: now,
      isRead: false,
      kind: MessageKind.direct,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: [message, ...snap.messages],
        activity: snap.activity,
      ),
    );
    return message;
  }

  @override
  Future<void> markMessageRead(String messageId) async {
    final snap = await _ensureLoaded();
    var changed = false;
    final updated = snap.messages
        .map((m) {
          if (m.id == messageId && !m.isRead) {
            changed = true;
            return m.copyWith(isRead: true);
          }
          return m;
        })
        .toList(growable: false);
    if (!changed) return;
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: updated,
        activity: snap.activity,
      ),
    );
  }

  @override
  Future<Message> sendMemberReply({
    required String memberId,
    required String senderName,
    required String body,
  }) async {
    final snap = await _ensureLoaded();
    final now = _now();
    final reply = Message(
      id: 'msg_reply_${memberId}_${now.millisecondsSinceEpoch}',
      senderName: senderName,
      recipientMemberId: memberId,
      body: body,
      sentAt: now,
      isRead: true,
      kind: MessageKind.direct,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: [reply, ...snap.messages],
        activity: snap.activity,
      ),
    );
    return reply;
  }

  @override
  Future<bool> completeOrder(String orderId) async {
    final snap = await _ensureLoaded();
    final idx = snap.orders.indexWhere((o) => o.id == orderId);
    if (idx < 0) return false;
    final order = snap.orders[idx];
    if (order.totalCompleted < order.quantity) return false;
    if (order.status == KuralviOrderStatus.completed) return true;
    final now = _now();
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: [...snap.orders]
          ..[idx] = order.copyWith(
            status: KuralviOrderStatus.completed,
            completedAt: now,
          ),
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: snap.messages,
        activity: snap.activity,
      ),
    );
    return true;
  }

  @override
  Future<Order> updateOrder(Order order) async {
    final snap = await _ensureLoaded();
    final idx = snap.orders.indexWhere((o) => o.id == order.id);
    if (idx < 0) throw StateError('Order ${order.id} not found');
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: [...snap.orders]..[idx] = order,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: snap.messages,
        activity: snap.activity,
      ),
    );
    return order;
  }

  @override
  Future<List<Allocation>> suggestAllocation(
    int qty,
    int days, {
    String? skill,
    String? product,
  }) async {
    if (qty <= 0 || days <= 0) return const <Allocation>[];
    final snap = await _ensureLoaded();

    final maxPerMember = (((40 * days) / 7).floor() ~/ 5) * 5;
    if (maxPerMember <= 0) return const <Allocation>[];

    final desiredSkill = (skill != null && skill.trim().isNotEmpty)
        ? skill.trim().toLowerCase()
        : _inferSkill(product);

    final workerPool = snap.members
        .where((m) => m.role == MemberRole.member)
        .toList(growable: false);
    var candidates = desiredSkill == null
        ? workerPool
        : workerPool
              .where((m) => m.skills.contains(desiredSkill))
              .toList(growable: false);
    if (candidates.isEmpty && desiredSkill != null) {
      candidates = snap.members
          .where((m) => m.skills.contains(desiredSkill))
          .toList(growable: false);
    }
    if (candidates.isEmpty) {
      candidates = workerPool.isNotEmpty ? workerPool : snap.members;
    }

    final completionRates = _memberCompletionRates(snap);
    final weights = <String, double>{
      for (final m in candidates)
        m.id: math.max(0.25, completionRates[m.id] ?? 0.75),
    };
    final totalWeight = weights.values.fold<double>(0, (s, w) => s + w);

    final maxTotal = candidates.length * maxPerMember;
    final targetQty = math.min(((qty + 2) ~/ 5) * 5, maxTotal);
    if (targetQty <= 0) return const <Allocation>[];

    final assigned = <String, int>{};
    final remainders = <({String id, double rem, double rate})>[];
    var allocatedSum = 0;

    for (final m in candidates) {
      final rate = weights[m.id]!;
      final rawShare = targetQty * (rate / totalWeight);
      final floored5 = math.min((rawShare ~/ 5) * 5, maxPerMember);
      assigned[m.id] = floored5;
      allocatedSum += floored5;
      remainders.add((id: m.id, rem: rawShare - floored5, rate: rate));
    }

    remainders.sort((a, b) {
      final cmpRem = b.rem.compareTo(a.rem);
      if (cmpRem != 0) return cmpRem;
      return b.rate.compareTo(a.rate);
    });

    while (allocatedSum + 5 <= targetQty) {
      var progressed = false;
      for (final entry in remainders) {
        if (allocatedSum + 5 > targetQty) break;
        final cur = assigned[entry.id] ?? 0;
        if (cur + 5 <= maxPerMember) {
          assigned[entry.id] = cur + 5;
          allocatedSum += 5;
          progressed = true;
        }
      }
      if (!progressed) break;
    }

    return [
      for (final m in candidates)
        if ((assigned[m.id] ?? 0) > 0)
          Allocation(memberId: m.id, assigned: assigned[m.id]!),
    ];
  }

  @override
  Future<int> getPendingPayoutsTotal() async {
    final payments = (await _ensureLoaded()).payments;
    return payments
        .where((p) => p.status == PaymentStatus.due)
        .fold<int>(0, (sum, p) => sum + p.amount);
  }

  @override
  Future<int> getThisMonthRevenue() async {
    final orders = (await _ensureLoaded()).orders;
    final cutoff = _now().subtract(const Duration(days: 30));
    return orders
        .where((o) {
          if (o.status != KuralviOrderStatus.completed) return false;
          final completedDate = o.completedAt ?? o.deadline;
          return !completedDate.isBefore(cutoff);
        })
        .fold<int>(0, (sum, o) => sum + o.buyerRevenue);
  }

  @override
  Future<int> getMemberLifetimeEarnings(String memberId) async {
    final payments = (await _ensureLoaded()).payments;
    return payments
        .where((p) => p.memberId == memberId && p.status == PaymentStatus.paid)
        .fold<int>(0, (sum, p) => sum + p.amount);
  }

  @override
  Future<({int totalPayout, int paid, int dueNow, int remainingOnCompletion})>
  getOrderPayoutSummary(String orderId) async {
    final snap = await _ensureLoaded();
    Order? order;
    for (final candidate in snap.orders) {
      if (candidate.id == orderId) {
        order = candidate;
        break;
      }
    }
    if (order == null) {
      throw StateError('Order $orderId not found');
    }
    final orderPayments = snap.payments.where((p) => p.orderId == orderId);
    final paid = orderPayments
        .where((p) => p.status == PaymentStatus.paid)
        .fold<int>(0, (sum, p) => sum + p.amount);
    final dueNow = orderPayments
        .where((p) => p.status == PaymentStatus.due)
        .fold<int>(0, (sum, p) => sum + p.amount);
    final totalPayout = order.totalMemberPayout;
    final remaining = math.max(0, totalPayout - paid - dueNow);
    return (
      totalPayout: totalPayout,
      paid: paid,
      dueNow: dueNow,
      remainingOnCompletion: remaining,
    );
  }

  @override
  Future<Member> addMember(Member member) async {
    final snap = await _ensureLoaded();
    final now = _now();
    final effective = member.id.trim().isEmpty
        ? member.copyWith(id: 'mem_${now.millisecondsSinceEpoch}')
        : member;
    final updatedMembers = [...snap.members, effective];
    final activityItem = ActivityItem(
      id: 'act_mem_${effective.id}_${now.millisecondsSinceEpoch}',
      title: '${effective.name} joined ${snap.shg.name}',
      subtitle: effective.skills.join(', '),
      occurredAt: now,
      kind: ActivityKind.allocation,
      memberId: effective.id,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: updatedMembers,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: snap.messages,
        activity: [activityItem, ...snap.activity],
      ),
    );
    return effective;
  }

  @override
  Future<Message> sendDirectMessage({
    required String memberId,
    required String body,
  }) async {
    final snap = await _ensureLoaded();
    final now = _now();
    final message = Message(
      id: 'msg_dir_${memberId}_${now.millisecondsSinceEpoch}',
      senderName: _memberName(snap.members, snap.shg.leaderId),
      recipientMemberId: memberId,
      body: body,
      sentAt: now,
      isRead: false,
      kind: MessageKind.direct,
    );
    await _persist(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: snap.orders,
        progressReports: snap.progressReports,
        payments: snap.payments,
        messages: [message, ...snap.messages],
        activity: snap.activity,
      ),
    );
    return message;
  }

  @override
  Future<ShgDashboardMetrics> getDashboardMetrics() async {
    final snap = await _ensureLoaded();
    final activeOrderCount = snap.orders
        .where((o) => o.status == KuralviOrderStatus.active)
        .length;
    final pendingPayoutsTotal = await getPendingPayoutsTotal();
    final thisMonthRevenue = await getThisMonthRevenue();
    return ShgDashboardMetrics(
      activeOrderCount: activeOrderCount,
      memberCount: snap.members.length,
      pendingPayoutsTotal: pendingPayoutsTotal,
      thisMonthRevenue: thisMonthRevenue,
    );
  }

  static String _memberName(List<Member> members, String memberId) {
    for (final m in members) {
      if (m.id == memberId) return m.name;
    }
    return memberId;
  }

  static String? _inferSkill(String? product) => inferSkillForProduct(product);

  static Map<String, double> _memberCompletionRates(KuralviDemoSnapshot snap) {
    final assigned = <String, int>{};
    final completed = <String, int>{};
    for (final order in snap.orders) {
      for (final line in order.allocations) {
        assigned[line.memberId] =
            (assigned[line.memberId] ?? 0) + line.assigned;
        completed[line.memberId] =
            (completed[line.memberId] ?? 0) + line.completed;
      }
    }
    return <String, double>{
      for (final entry in assigned.entries)
        if (entry.value > 0)
          entry.key: (completed[entry.key] ?? 0) / entry.value,
    };
  }
}
