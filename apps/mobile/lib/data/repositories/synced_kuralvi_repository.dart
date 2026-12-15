import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/repositories/kuralvi_repository.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_mobile/data/repositories/server_snapshot_mapper.dart';
import 'package:kuralvi_mobile/data/seed/mullai_demo_seed.dart';

const int _maxOpsPerPush = 100;
const int _paisePerRupee = 100;
const Duration _foregroundSyncWait = Duration(seconds: 4);
const Set<int> _badRequestCodes = {400, 413, 422};

/// Keeps the on-device repository and the website on the same rows.
///
/// Every change is made on the phone first, so the app works with no internet.
/// It is also queued and sent to the server. The server's reply then replaces
/// the local rows, but only when no unsent change would be lost by that.
final class SyncedKuralviRepository implements KuralviRepository {
  SyncedKuralviRepository({
    required MockKuralviRepository local,
    required AppSyncGateway gateway,
    required bool Function() canSync,
    required String Function() languageCode,
    this.onChanged,
    this.onSyncFinished,
    this.onRejected,
  }) : _local = local,
       _gateway = gateway,
       _canSync = canSync,
       _languageCode = languageCode;

  final MockKuralviRepository _local;
  final AppSyncGateway _gateway;
  final bool Function() _canSync;
  final String Function() _languageCode;

  /// The local rows were replaced by different server rows.
  final void Function()? onChanged;

  /// Called after each attempt with whether the server was reached.
  final void Function({required bool succeeded})? onSyncFinished;

  /// The server refused this many queued changes; they were undone.
  final void Function(int count)? onRejected;

  final Random _random = Random.secure();
  List<AppOpDto> _queue = const <AppOpDto>[];
  Map<String, AppOrderDto> _serverOrders = const <String, AppOrderDto>{};
  Map<String, String> _finalOrderIds = const <String, String>{};
  int _mutationCount = 0;
  int _openMutations = 0;
  bool _syncAgain = false;
  Future<bool>? _running;

  int get pendingOpCount => _queue.length;

  /// Sends queued changes, then loads the latest rows. Returns false when the
  /// server could not be reached. Calls made while a sync runs share it.
  Future<bool> sync() {
    if (!_canSync()) return Future<bool>.value(false);
    final running = _running;
    if (running != null) {
      _syncAgain = true;
      return running;
    }
    return _running = _syncUntilSettled();
  }

  Future<bool> _syncUntilSettled() async {
    try {
      var succeeded = false;
      do {
        _syncAgain = false;
        succeeded = await _syncOnce();
      } while (succeeded && (_syncAgain || _queue.isNotEmpty) && _canSync());
      onSyncFinished?.call(succeeded: succeeded);
      return succeeded;
    } finally {
      _running = null;
    }
  }

  Future<bool> _syncOnce() async {
    final mutationsBefore = _mutationCount;
    try {
      final batch = _queue.take(_maxOpsPerPush).toList(growable: false);
      final snapshot = batch.isEmpty
          ? await _gateway.fetchSnapshot()
          : await _pushBatch(batch);
      final isCurrent =
          _queue.isEmpty &&
          _openMutations == 0 &&
          _mutationCount == mutationsBefore;
      if (snapshot == null || !isCurrent) {
        _syncAgain = true;
      } else {
        await _applySnapshot(snapshot);
      }
      return true;
    } on Object {
      // Offline, signed out or a broken reply: queued changes stay queued and
      // the next attempt repeats them. `onSyncFinished` reports the failure.
      return false;
    }
  }

  /// Returns null when the whole batch was dropped without a fresh snapshot.
  Future<AppSnapshotDto?> _pushBatch(List<AppOpDto> batch) async {
    try {
      final reply = await _gateway.pushOps(batch);
      await _settle(batch, reply.results);
      return reply.snapshot;
    } on ApiError catch (err) {
      if (!_badRequestCodes.contains(err.statusCode)) rethrow;
      // One malformed change fails the whole request, so find it by sending
      // them one at a time instead of blocking the queue for ever.
      if (batch.length == 1) {
        _dropFromQueue(batch);
        onRejected?.call(1);
        return null;
      }
      AppSnapshotDto? latest;
      for (final op in batch) {
        final current = _queue.where((q) => q.opId == op.opId).firstOrNull;
        if (current != null) latest = await _pushBatch([current]) ?? latest;
      }
      return latest;
    }
  }

  Future<void> _settle(
    List<AppOpDto> sent,
    List<AppOpResultDto> results,
  ) async {
    _dropFromQueue(sent);
    final resultsById = {for (final r in results) r.opId: r};
    for (final op in sent.where((o) => o.type == 'create_order')) {
      final finalId = resultsById[op.opId]?.orderId;
      if (finalId == null) continue;
      _finalOrderIds = {..._finalOrderIds, op.opId: finalId};
      if (finalId != op.orderId) await _renameOrder(op.orderId!, finalId);
    }
    final rejected = results.where((r) => r.isRejected).length;
    if (rejected > 0) onRejected?.call(rejected);
  }

  void _dropFromQueue(List<AppOpDto> sent) {
    final sentIds = {for (final op in sent) op.opId};
    _queue = _queue.where((op) => !sentIds.contains(op.opId)).toList();
  }

  /// The website had already used this order number.
  Future<void> _renameOrder(String from, String to) async {
    _queue = [
      for (final op in _queue)
        if (op.orderId == from) op.withOrderId(to) else op,
    ];
    final snap = await _local.loadSnapshot();
    await _local.replaceSnapshot(
      KuralviDemoSnapshot(
        shg: snap.shg,
        members: snap.members,
        orders: [
          for (final o in snap.orders)
            if (o.id == from) o.copyWith(id: to) else o,
        ],
        progressReports: [
          for (final r in snap.progressReports)
            if (r.orderId == from) r.copyWith(orderId: to) else r,
        ],
        payments: [
          for (final p in snap.payments)
            if (p.orderId == from) p.copyWith(orderId: to) else p,
        ],
        messages: snap.messages,
        activity: snap.activity,
      ),
    );
  }

  Future<void> _applySnapshot(AppSnapshotDto server) async {
    final before = await _local.loadSnapshot();
    final after = mapServerSnapshot(
      server,
      local: before,
      languageCode: _languageCode(),
    );
    _serverOrders = {for (final o in server.orders) o.id: o};
    if (jsonEncode(before.toJson()) == jsonEncode(after.toJson())) return;
    await _local.replaceSnapshot(after);
    onChanged?.call();
  }

  // ---- Changes -----------------------------------------------------------

  /// Runs [change] on the phone and queues the op it returns. The caller gets
  /// the local result at once; the upload continues in the background.
  Future<T> _mutate<T>(
    Future<T> Function() change,
    AppOpDto? Function(T result) opFor,
  ) async {
    _mutationCount += 1;
    _openMutations += 1;
    try {
      final result = await change();
      final op = opFor(result);
      if (op != null) _queue = [..._queue, op];
      return result;
    } finally {
      _openMutations -= 1;
      if (_queue.isNotEmpty) unawaited(sync());
    }
  }

  AppOpDto _op(String type, Map<String, Object?> fields) {
    final suffix = List<String>.generate(
      12,
      (_) => _random.nextInt(16).toRadixString(16),
    ).join();
    final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
    return AppOpDto(opId: 'app_${stamp}_$suffix', type: type, fields: fields);
  }

  static String _isoDate(DateTime value) {
    final day = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${day.year}-${two(day.month)}-${two(day.day)}';
  }

  static List<Map<String, Object?>> _allocationLines(List<Allocation> lines) =>
      [
        for (final a in lines) {'member_id': a.memberId, 'units': a.assigned},
      ];

  @override
  Future<Order> createOrder(Order order) async {
    String? opId;
    final created = await _mutate(() => _local.createOrder(order), (o) {
      final op = _op('create_order', {
        'order_id': o.id,
        'product_name': o.product,
        'product_name_ta': o.productTa,
        'quantity': o.quantity,
        'unit': o.unit,
        'rate_paise_per_unit': o.ratePerUnit * _paisePerRupee,
        'order_value_paise': o.buyerRevenue * _paisePerRupee,
        'buyer_name': o.buyerName,
        'deadline': _isoDate(o.deadline),
        'created_at': o.createdAt.millisecondsSinceEpoch,
        'is_draft': o.status == KuralviOrderStatus.draft,
        'by_voice': o.createdVia == OrderSource.voice,
        'transcript': o.transcript,
        'notes': o.notes,
        'allocations': _allocationLines(o.allocations),
      });
      opId = op.opId;
      return op;
    });
    // Online, wait a moment so the caller opens the order by its final number.
    await sync().timeout(_foregroundSyncWait, onTimeout: () => false);
    final finalId = _finalOrderIds[opId];
    if (finalId == null) return created;
    return await _local.getOrder(finalId) ?? created;
  }

  @override
  Future<Order> saveAllocation(String orderId, List<Allocation> allocations) =>
      _mutate(
        () => _local.saveAllocation(orderId, allocations),
        _saveAllocationOp,
      );

  AppOpDto _saveAllocationOp(Order order) => _op('save_allocation', {
    'order_id': order.id,
    'allocations': _allocationLines(order.allocations),
  });

  @override
  Future<Order> applyReassignment({
    required String orderId,
    required String fromMemberId,
    required String toMemberId,
    required int units,
  }) => _mutate(
    () => _local.applyReassignment(
      orderId: orderId,
      fromMemberId: fromMemberId,
      toMemberId: toMemberId,
      units: units,
    ),
    _saveAllocationOp,
  );

  @override
  Future<bool> cancelOrder(String orderId) => _mutate(
    () => _local.cancelOrder(orderId),
    (done) => done ? _op('cancel_order', {'order_id': orderId}) : null,
  );

  @override
  Future<ProgressReport> addProgress(
    String orderId,
    String memberId,
    int units,
    String transcript,
  ) => _mutate(
    () => _local.addProgress(orderId, memberId, units, transcript),
    (report) => _op('add_progress', {
      'order_id': orderId,
      'member_id': memberId,
      'units': units,
      'transcript': transcript,
      'reported_at': report.reportedAt.millisecondsSinceEpoch,
    }),
  );

  @override
  Future<Payment> markPaid(String paymentId) async {
    final wasDue = (await _local.getPayments()).any(
      (p) => p.id == paymentId && p.status == PaymentStatus.due,
    );
    return _mutate(
      () => _local.markPaid(paymentId),
      (paid) => wasDue
          ? _op('pay_member', {
              'order_id': paid.orderId,
              'member_id': paid.memberId,
            })
          : null,
    );
  }

  @override
  Future<List<Payment>> payAllDue(String orderId) => _mutate(
    () => _local.payAllDue(orderId),
    (paid) => paid.isEmpty
        ? null
        : _op('pay_member', {'order_id': orderId, 'member_id': null}),
  );

  @override
  Future<bool> completeOrder(String orderId) => _mutate(
    () => _local.completeOrder(orderId),
    (done) => done ? _op('complete_order', {'order_id': orderId}) : null,
  );

  @override
  Future<Order> updateOrder(Order order) => _mutate(
    () => _local.updateOrder(order),
    (o) => _op('update_order', {
      'order_id': o.id,
      'buyer_name': o.buyerName,
      'rate_paise_per_unit': _ratePaise(o),
      'order_value_paise': _orderValuePaise(o),
      'deadline': _isoDate(o.deadline),
      'notes': o.notes,
    }),
  );

  /// The app rounds to rupees. An untouched amount goes back with the exact
  /// paise the server sent, so editing a note can never change money.
  int _ratePaise(Order order) {
    final server = _serverOrders[order.id];
    final untouched =
        server != null &&
        rupeesFromPaise(server.ratePaisePerUnit) == order.ratePerUnit;
    return untouched
        ? server.ratePaisePerUnit
        : order.ratePerUnit * _paisePerRupee;
  }

  int _orderValuePaise(Order order) {
    final server = _serverOrders[order.id];
    final untouched =
        server != null &&
        server.quantity == order.quantity &&
        buyerPriceRupees(server) == order.buyerPricePerUnit;
    return untouched
        ? server.orderValuePaise
        : order.buyerRevenue * _paisePerRupee;
  }

  @override
  Future<Member> addMember(Member member) => _mutate(
    () => _local.addMember(member),
    (m) => _op('add_member', {
      'member_id': m.id,
      'display_name': m.name,
      'phone': m.phone,
      'skills': m.skills,
    }),
  );

  /// Records a member's own yes or no to cloud voice. Waits for the upload,
  /// because the server refuses speech requests until it knows the answer.
  Future<void> recordCloudConsent({
    required String memberId,
    required bool granted,
  }) async {
    await _mutate(
      () async {},
      (_) => _op('set_consent', {'member_id': memberId, 'granted': granted}),
    );
    await sync().timeout(_foregroundSyncWait, onTimeout: () => false);
  }

  @override
  Future<void> resetDemoData() async {
    _queue = const <AppOpDto>[];
    await _local.resetDemoData();
    unawaited(sync());
  }

  // ---- Phone-only messages -------------------------------------------------

  @override
  Future<int> notifyAssignedMembers(String orderId) =>
      _local.notifyAssignedMembers(orderId);

  @override
  Future<Message> sendReminder({
    required String orderId,
    required String memberId,
  }) => _local.sendReminder(orderId: orderId, memberId: memberId);

  @override
  Future<Message> sendDirectMessage({
    required String memberId,
    required String body,
  }) => _local.sendDirectMessage(memberId: memberId, body: body);

  @override
  Future<Message> sendMemberReply({
    required String memberId,
    required String senderName,
    required String body,
  }) => _local.sendMemberReply(
    memberId: memberId,
    senderName: senderName,
    body: body,
  );

  @override
  Future<void> markMessageRead(String messageId) =>
      _local.markMessageRead(messageId);

  // ---- Reads, always from the phone ----------------------------------------

  @override
  Future<Shg> getShg() => _local.getShg();

  @override
  Future<List<Member>> getMembers() => _local.getMembers();

  @override
  Future<List<Order>> getOrders({KuralviOrderStatus? status}) =>
      _local.getOrders(status: status);

  @override
  Future<Order?> getOrder(String id) => _local.getOrder(id);

  @override
  Future<List<Payment>> getPayments({String? orderId, String? memberId}) =>
      _local.getPayments(orderId: orderId, memberId: memberId);

  @override
  Future<List<Message>> getMessages(String memberId) =>
      _local.getMessages(memberId);

  @override
  Future<List<ActivityItem>> getActivity() => _local.getActivity();

  @override
  Future<List<OrderDelayAlert>> delayAlerts(String orderId) =>
      _local.delayAlerts(orderId);

  @override
  Future<List<ProgressReport>> getProgressReports({
    String? orderId,
    String? memberId,
  }) => _local.getProgressReports(orderId: orderId, memberId: memberId);

  @override
  Future<List<Allocation>> suggestAllocation(
    int qty,
    int days, {
    String? skill,
    String? product,
  }) => _local.suggestAllocation(qty, days, skill: skill, product: product);

  @override
  Future<int> getPendingPayoutsTotal() => _local.getPendingPayoutsTotal();

  @override
  Future<int> getThisMonthRevenue() => _local.getThisMonthRevenue();

  @override
  Future<int> getMemberLifetimeEarnings(String memberId) =>
      _local.getMemberLifetimeEarnings(memberId);

  @override
  Future<({int totalPayout, int paid, int dueNow, int remainingOnCompletion})>
  getOrderPayoutSummary(String orderId) =>
      _local.getOrderPayoutSummary(orderId);

  @override
  Future<ShgDashboardMetrics> getDashboardMetrics() =>
      _local.getDashboardMetrics();
}
