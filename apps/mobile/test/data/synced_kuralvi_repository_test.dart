import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';

final _now = DateTime(2026, 12, 15, 10);

Map<String, dynamic> _order(
  String id, {
  String buyer = 'Website Buyer',
  int ratePaise = 1250,
  int valuePaise = 1000000,
  int completed = 0,
}) => <String, dynamic>{
  'id': id,
  'product_name': 'Coir Mats',
  'product_name_ta': '',
  'quantity': 300,
  'unit': 'pcs',
  'rate_paise_per_unit': ratePaise,
  'order_value_paise': valuePaise,
  'buyer_name': buyer,
  'created_at': _now.millisecondsSinceEpoch,
  'deadline': '2026-12-25',
  'completed_at': null,
  'status': 'active',
  'intake_channel': 'web',
  'transcript': null,
  'notes': null,
  'allocations': [
    {
      'member_id': 'mem_meena',
      'assigned_units': 300,
      'completed_units': completed,
    },
  ],
};

AppSnapshotDto _snapshot(
  List<Map<String, dynamic>> orders, {
  List<Map<String, dynamic>> payments = const [],
  List<Map<String, dynamic>> activity = const [],
}) => AppSnapshotDto.fromJson(<String, dynamic>{
  'server_time_ms': _now.millisecondsSinceEpoch,
  'group': <String, dynamic>{
    'id': 'grp_mullai',
    'name': 'Mullai SHG',
    'village': 'Perur',
    'district': 'Coimbatore',
    'state': 'Tamil Nadu',
    'leader_id': 'mem_kavitha',
  },
  'members': [
    for (final (id, name, role) in [
      ('mem_kavitha', 'Kavitha R', 'leader'),
      ('mem_meena', 'Meena K', 'approver'),
    ])
      <String, dynamic>{
        'id': id,
        'display_name': name,
        'display_name_ta': '',
        'role': role,
        'skills': ['stitching'],
        'phone_e164': '+919842210002',
        'active': true,
        'cloud_ai_consented': false,
      },
  ],
  'orders': orders,
  'payments': payments,
  'progress': <Map<String, dynamic>>[],
  'announcements': [
    <String, dynamic>{
      'id': 'ann_1',
      'text_ta': 'கூட்டம்',
      'text_en': 'Meeting',
      'created_at': _now.millisecondsSinceEpoch,
    },
  ],
  'activity': activity,
});

final class _FakeServer implements AppSyncGateway {
  List<Map<String, dynamic>> orders = [_order('ORD-0201')];
  List<Map<String, dynamic>> payments = [];
  List<Map<String, dynamic>> activity = [];
  final List<AppOpDto> received = [];
  bool offline = false;
  Completer<void>? holdFetch;
  AppOpResultDto Function(AppOpDto op)? answer;

  @override
  Future<AppSnapshotDto> fetchSnapshot() async {
    if (offline) throw StateError('offline');
    final reply = _snapshot(orders, payments: payments, activity: activity);
    await holdFetch?.future;
    return reply;
  }

  @override
  Future<AppOpsResultDto> pushOps(List<AppOpDto> ops) async {
    if (offline) throw StateError('offline');
    if (ops.any((op) => op.fields['phone'] == 'bad')) {
      throw const ApiError(
        code: 'VALIDATION',
        message: '',
        messageTa: '',
        statusCode: 422,
      );
    }
    received.addAll(ops);
    final results = [
      for (final op in ops)
        answer?.call(op) ??
            AppOpResultDto(
              opId: op.opId,
              status: 'applied',
              errorCode: null,
              orderId: op.type == 'create_order' ? op.orderId : null,
            ),
    ];
    return AppOpsResultDto(
      results: results,
      snapshot: _snapshot(orders, payments: payments, activity: activity),
    );
  }
}

void main() {
  late _FakeServer server;
  late MockKuralviRepository local;
  late SyncedKuralviRepository repo;
  late bool online;
  late int changes;
  late int rejected;

  setUp(() {
    server = _FakeServer();
    online = true;
    changes = 0;
    rejected = 0;
    local = MockKuralviRepository(nowProvider: () => _now);
    repo = SyncedKuralviRepository(
      local: local,
      gateway: server,
      canSync: () => online,
      languageCode: () => 'ta',
      onChanged: () => changes += 1,
      onRejected: (count) => rejected += count,
    );
  });

  test('shows the website rows after a sync', () async {
    server
      ..payments = [
        <String, dynamic>{
          'id': 'due_ORD-0201_mem_meena',
          'order_id': 'ORD-0201',
          'member_id': 'mem_meena',
          'amount_paise': 125000,
          'status': 'due',
          'paid_at': null,
          'method': 'UPI',
        },
      ]
      ..activity = [
        <String, dynamic>{
          'id': 'a1',
          'at': _now.millisecondsSinceEpoch,
          'action': 'record_progress',
          'order_id': 'ORD-0201',
          'member_id': 'mem_meena',
          'units': 10,
          'amount_paise': null,
        },
        <String, dynamic>{
          'id': 'a2',
          'at': _now.millisecondsSinceEpoch,
          'action': 'ledger_mismatch',
          'order_id': null,
          'member_id': null,
          'units': null,
          'amount_paise': null,
        },
      ];

    expect(await repo.sync(), isTrue);

    final order = (await repo.getOrders()).single;
    expect(order.id, 'ORD-0201');
    expect(order.deadline, DateTime(2026, 12, 25, 23, 59, 59));
    expect(order.ratePerUnit, 13);
    expect(order.buyerRevenue, 10000, reason: 'exact, not 33 x 300');
    expect(await repo.getPendingPayoutsTotal(), 1250);
    final activity = await repo.getActivity();
    expect(activity.single.title, 'Meena K reported 10 pcs');
    final members = await repo.getMembers();
    expect(members.last.role, MemberRole.member);
    expect(members.last.phone, '+91 98422 10002');
    expect(members.last.upiId, isNotEmpty, reason: 'kept from the phone');
    final messages = await repo.getMessages('mem_meena');
    expect(messages.where((m) => m.body == 'கூட்டம்'), hasLength(1));
    expect(messages.where((m) => m.kind == MessageKind.direct), isNotEmpty);
    expect(changes, 1);

    await repo.sync();
    expect(changes, 1, reason: 'the same rows must not redraw the screen');
  });

  test('keeps changes made offline and sends them later in order', () async {
    await repo.sync();
    online = false;
    await repo.addProgress('ORD-0201', 'mem_meena', 20, '20 done');
    final due = (await repo.getPayments()).single;
    await repo.markPaid(due.id);
    expect(repo.pendingOpCount, 2);
    expect(server.received, isEmpty);

    online = true;
    server.offline = true;
    expect(await repo.sync(), isFalse);
    expect(repo.pendingOpCount, 2);
    expect((await repo.getOrders()).single.totalCompleted, 20);

    server
      ..offline = false
      ..orders = [_order('ORD-0201', completed: 20)];
    expect(await repo.sync(), isTrue);
    expect(server.received.map((o) => o.type), ['add_progress', 'pay_member']);
    expect(server.received.last.fields['member_id'], 'mem_meena');
    expect(repo.pendingOpCount, 0);
  });

  test('a slow download never overwrites a newer change', () async {
    await repo.sync();
    server.holdFetch = Completer<void>();
    final pull = repo.sync();
    await repo.addProgress('ORD-0201', 'mem_meena', 20, '');
    expect((await repo.getOrders()).single.totalCompleted, 20);
    server
      ..orders = [_order('ORD-0201', completed: 20)]
      ..holdFetch!.complete();
    expect(await pull, isTrue);
    expect(server.received.single.type, 'add_progress');
    expect((await repo.getOrders()).single.totalCompleted, 20);
  });

  test('follows the server when it renumbers an offline order', () async {
    await repo.sync();
    online = false;
    final created = await repo.createOrder(
      (await repo.getOrders()).single.copyWith(id: '', buyerName: 'Phone'),
    );
    expect(created.id, 'ORD-0202');
    online = true;
    server
      ..orders = [
        _order('ORD-0203', buyer: 'Phone'),
        _order('ORD-0202'),
        _order('ORD-0201'),
      ]
      ..answer = (op) => AppOpResultDto(
        opId: op.opId,
        status: 'applied',
        errorCode: null,
        orderId: 'ORD-0203',
      );
    await repo.sync();
    expect((await repo.getOrder('ORD-0203'))!.buyerName, 'Phone');
    expect((await repo.getOrder('ORD-0202'))!.buyerName, 'Website Buyer');
  });

  test('online, a new order opens with its final number', () async {
    await repo.sync();
    server
      ..orders = [_order('ORD-0209', buyer: 'Phone'), _order('ORD-0201')]
      ..answer = (op) => AppOpResultDto(
        opId: op.opId,
        status: 'applied',
        errorCode: null,
        orderId: 'ORD-0209',
      );
    final created = await repo.createOrder(
      (await repo.getOrders()).single.copyWith(id: '', buyerName: 'Phone'),
    );
    expect(created.id, 'ORD-0209');
  });

  test('editing the buyer sends back the exact paise', () async {
    await repo.sync();
    final order = (await repo.getOrders()).single;
    await repo.updateOrder(
      order.copyWith(buyerName: 'New', buyerPricePerUnit: 33, ratePerUnit: 13),
    );
    await repo.sync();
    final fields = server.received.single.fields;
    expect(fields['rate_paise_per_unit'], 1250);
    expect(fields['order_value_paise'], 1000000);

    await repo.updateOrder(order.copyWith(ratePerUnit: 20));
    await repo.sync();
    expect(server.received.last.fields['rate_paise_per_unit'], 2000);
  });

  test('a refused change is undone and reported, the rest go on', () async {
    await repo.sync();
    online = false;
    await repo.addMember(
      const Member(
        id: '',
        name: 'Bad Phone',
        initials: 'BP',
        role: MemberRole.member,
        skills: ['packing'],
        phone: 'bad',
        upiId: '',
        avatarColorIndex: 0,
      ),
    );
    await repo.addProgress('ORD-0201', 'mem_meena', 5, '');
    expect(await repo.getMembers(), hasLength(3));
    online = true;
    await repo.sync();
    expect(rejected, 1);
    expect(server.received.map((o) => o.type), ['add_progress']);
    expect(await repo.getMembers(), hasLength(2));
    expect(repo.pendingOpCount, 0);
  });

  test('consent is uploaded before the call returns', () async {
    await repo.recordCloudConsent(memberId: 'mem_meena', granted: true);
    expect(server.received.single.toJson(), containsPair('granted', true));
  });

  test('the offline phone data matches the shared website fixture', () async {
    final raw = File(
      '../../shared/fixtures/mullai_showcase.json',
    ).readAsStringSync();
    final fixture = jsonDecode(raw) as Map<String, dynamic>;
    List<Map<String, dynamic>> rows(String key) =>
        (fixture[key] as List<dynamic>).cast<Map<String, dynamic>>();

    expect(
      {for (final m in await local.getMembers()) m.id: m.name},
      {for (final m in rows('members')) m['id']: m['display_name']},
    );
    final orders = {for (final o in await local.getOrders()) o.id: o};
    expect(orders.keys.toSet(), {for (final o in rows('orders')) o['id']});
    for (final o in rows('orders')) {
      final phone = orders[o['id']]!;
      expect(phone.product, o['product_name']);
      expect(phone.quantity, o['quantity']);
      expect(phone.ratePerUnit * 100, o['rate_paise_per_unit']);
      expect(phone.buyerRevenue * 100, o['order_value_paise']);
      final done = <String, int>{};
      for (final p in rows('progress').where((p) => p['order_id'] == o['id'])) {
        done.update(
          p['member_id'] as String,
          (v) => v + (p['units'] as int),
          ifAbsent: () => p['units'] as int,
        );
      }
      expect(
        {for (final a in phone.allocations) a.memberId: a.assigned},
        {
          for (final a
              in (o['allocations'] as List<dynamic>)
                  .cast<Map<String, dynamic>>())
            a['member_id']: a['units'],
        },
      );
      expect({
        for (final a in phone.allocations)
          if (a.completed > 0) a.memberId: a.completed,
      }, done);
    }
    expect(
      {
        for (final p in await local.getPayments())
          if (p.status == PaymentStatus.paid)
            '${p.orderId}/${p.memberId}': p.amount * 100,
      },
      {
        for (final p in rows('payouts'))
          '${p['order_id']}/${p['member_id']}': p['amount_paise'],
      },
    );
  });
}
