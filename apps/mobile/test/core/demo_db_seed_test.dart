import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/core/agent/proposals.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/demo/demo_db_seed.dart';
import 'package:kuralvi_mobile/core/demo/demo_scenario_generator.dart';
import 'package:kuralvi_mobile/core/oplog/op_writer.dart';

File _demoWorldFile() {
  final direct = File('../../shared/fixtures/demo_world.json');
  if (direct.existsSync()) return direct;
  return File('shared/fixtures/demo_world.json');
}

void main() {
  const world = '{"group": {"id": "grp_mullai"}}';

  group('seedDemoDbIfRequested', () {
    test('does nothing when the switch is off (empty JSON)', () async {
      var seeded = 0;
      final outcome = await seedDemoDbIfRequested(
        worldJson: '',
        hasOrders: () async => false,
        seed: (_) async => seeded++,
      );
      expect(outcome, DemoSeedOutcome.disabled);
      expect(seeded, 0);
    });

    test('skips when the local database already has orders', () async {
      var seeded = 0;
      final outcome = await seedDemoDbIfRequested(
        worldJson: world,
        hasOrders: () async => true,
        seed: (_) async => seeded++,
      );
      expect(outcome, DemoSeedOutcome.alreadySeeded);
      expect(seeded, 0);
    });

    test('seeds once with the given JSON when the database is empty', () async {
      final seen = <String>[];
      final outcome = await seedDemoDbIfRequested(
        worldJson: world,
        hasOrders: () async => false,
        seed: (json) async => seen.add(json),
      );
      expect(outcome, DemoSeedOutcome.seeded);
      expect(seen, [world]);
    });

    test('returns failed and reports the error when seeding throws', () async {
      final errors = <Object>[];
      final outcome = await seedDemoDbIfRequested(
        worldJson: world,
        hasOrders: () async => false,
        seed: (_) async => throw StateError('boom'),
        onError: (e, _) => errors.add(e),
      );
      expect(outcome, DemoSeedOutcome.failed);
      expect(errors.single, isA<StateError>());
    });
  });

  test('switch is off by default (no dart-define in tests)', () {
    expect(kDemoSeedWorldJson, isEmpty);
  });

  test(
    'backdated demo order starts before its seeded progress, so the '
    'forecast sees Jaya late',
    () async {
      final db = KuralviDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final writer = OpWriter(
        db: db,
        deviceId: 'dev_demo_seed_test',
        nowProvider: () => DateTime.utc(2026, 12, 8, 9),
      );
      final summary = await DemoScenarioGenerator(
        db: db,
        opWriter: writer,
      ).seedFromJsonString(_demoWorldFile().readAsStringSync());

      await backdateDemoOrderStart(db, summary.orderId);

      final order = (await db.getOrderById(summary.orderId))!;
      expect(order.createdAt, kDemoOrderStartUtc.millisecondsSinceEpoch);
      final allocs = await db.getAllocationLinesForOrder(summary.orderId);
      final inputs = buildForecastInputs(
        order: order,
        activeAllocs: allocs,
        progress: await db.getProgressEntriesForOrder(summary.orderId),
        nowUtc: DateTime.utc(2026, 12, 8, 9),
      );
      expect(inputs.elapsedDays, 8);
      expect(inputs.remainingDays, 12);
      final forecast = forecastOrder(
        members: inputs.memberProgress,
        daysElapsed: inputs.elapsedDays,
        daysRemaining: inputs.remainingDays,
      );
      expect((forecast as Ok<OrderForecast>).value.alertRequired, isTrue);
    },
  );
}
