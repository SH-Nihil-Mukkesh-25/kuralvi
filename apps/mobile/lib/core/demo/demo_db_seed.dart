/// Demo-video only switch (see `docs/DEVIATIONS.md`, "Demo DB seed switch").
///
/// Off by default. A demo build passes the contents of
/// `shared/fixtures/demo_world.json` as `KURALVI_DEMO_SEED_JSON` through
/// `--dart-define-from-file`. On launch the app then seeds its local Drift
/// database once from it with the existing `DemoScenarioGenerator`, so the
/// Drift-backed leader screens (costing, delay, ledger, payout) have the demo
/// order. Normal builds carry no fixture.
library;

import 'package:drift/drift.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';

const String kDemoSeedWorldJson = String.fromEnvironment(
  'KURALVI_DEMO_SEED_JSON',
);

enum DemoSeedOutcome { disabled, alreadySeeded, seeded, failed }

/// Seeds only when the switch is on and the local database has no orders yet,
/// so a cleared app gets a fresh, repeatable demo state and an already-used
/// one keeps its progress.
Future<DemoSeedOutcome> seedDemoDbIfRequested({
  required String worldJson,
  required Future<bool> Function() hasOrders,
  required Future<void> Function(String worldJson) seed,
  void Function(Object error, StackTrace stack)? onError,
}) async {
  if (worldJson.isEmpty) return DemoSeedOutcome.disabled;
  if (await hasOrders()) return DemoSeedOutcome.alreadySeeded;
  try {
    await seed(worldJson);
    return DemoSeedOutcome.seeded;
  } on Object catch (error, stack) {
    onError?.call(error, stack);
    return DemoSeedOutcome.failed;
  }
}

/// Start day of the seeded demo order. The fixture's progress history is dated
/// 2026-12-01..08 against a 2026-12-20 deadline (day 8 of 20), but the op
/// writer stamps `createdAt` with the seeding time. Without this the delay
/// forecast would see one elapsed day and never flag the behind member.
final DateTime kDemoOrderStartUtc = DateTime.utc(2026, 11, 30);

/// Demo seed data only: moves the seeded order's start to [kDemoOrderStartUtc].
Future<void> backdateDemoOrderStart(KuralviDatabase db, String orderId) async {
  await (db.update(db.orders)..where((t) => t.id.equals(orderId))).write(
    OrdersCompanion(
      createdAt: Value(kDemoOrderStartUtc.millisecondsSinceEpoch),
    ),
  );
}
