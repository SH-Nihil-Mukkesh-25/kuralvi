import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_mobile/features/shared/simulated_ivr_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

void main() {
  final fixedNow = DateTime(2026, 12, 6, 10);

  Future<(ProviderContainer, MockKuralviRepository)> open(
    WidgetTester tester, {
    String location = '/ivr',
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MockKuralviRepository(nowProvider: () => fixedNow);
    final c = ProviderContainer(
      overrides: [
        activeProfileProvider.overrideWith(
          (ref) => const ActiveProfile(
            id: 'mem_meena',
            name: 'Meena K',
            role: Role.member,
          ),
        ),
        localeProvider.overrideWith((ref) => const Locale('en')),
        nowProvider.overrideWithValue(() => fixedNow),
        kuralviRepositoryProvider.overrideWithValue(repo),
        appDbProvider.overrideWithValue(db),
        onlineConnectivityProvider.overrideWith((ref) => true),
        syncStateProvider.overrideWith((ref) => SyncVisualState.synced),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: KuralviMobileApp(initialLocation: location),
      ),
    );
    await tester.pumpAndSettle();
    return (c, repo);
  }

  Future<void> press(WidgetTester tester, String key) async {
    final f = find.byKey(Key('ivr_key_$key'));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> callBack(WidgetTester tester) async {
    final meena = find.byKey(const Key('ivr_member_mem_meena'));
    await tester.ensureVisible(meena);
    await tester.pumpAndSettle();
    await tester.tap(meena);
    await tester.pumpAndSettle();
    final call = find.byKey(const Key('ivr_missed_call_btn'));
    await tester.ensureVisible(call);
    await tester.pumpAndSettle();
    await tester.tap(call);
    await tester.pumpAndSettle();
  }

  testWidgets('is labelled Simulated and the call back speaks her work', (
    tester,
  ) async {
    final (c, _) = await open(tester);
    expect(find.textContaining('Simulated'), findsWidgets);

    await callBack(tester);

    final spoken = c.read(lastSpokenTextProvider)!;
    expect(spoken, contains('60 of 120'));
    expect(spoken, contains('Press 1'));
    expect(find.byKey(const Key('ivr_script')), findsOneWidget);
  });

  testWidgets('press 1, type 15, #, then 1 saves progress tagged as IVR', (
    tester,
  ) async {
    final (c, repo) = await open(tester);
    await callBack(tester);

    await press(tester, '1');
    await press(tester, '1');
    await press(tester, '5');
    await press(tester, 'hash');
    expect(c.read(lastSpokenTextProvider), contains('You typed 15'));

    await press(tester, '1');
    expect(find.byKey(const Key('ivr_saved')), findsOneWidget);

    final reports = await repo.getProgressReports(memberId: 'mem_meena');
    final ivr = reports.where(
      (r) => r.transcript.startsWith('[Simulated IVR]'),
    );
    expect(ivr, hasLength(1));
    expect(ivr.single.units, 15);
    expect(ivr.single.orderId, 'ORD-0108');
  });

  testWidgets('more than the work left is refused and nothing is saved', (
    tester,
  ) async {
    final (c, repo) = await open(tester);
    await callBack(tester);
    await press(tester, '1');
    for (final d in ['9', '9', '9']) {
      await press(tester, d);
    }
    await press(tester, 'hash');

    expect(c.read(lastSpokenTextProvider), contains('more than'));
    final reports = await repo.getProgressReports(memberId: 'mem_meena');
    expect(
      reports.where((r) => r.transcript.startsWith('[Simulated IVR]')),
      isEmpty,
    );
  });

  testWidgets('Me screen opens the missed-call line', (tester) async {
    await open(tester, location: '/m/me');
    final tile = find.byKey(const Key('m12_ivr'));
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(SimulatedIvrScreen), findsOneWidget);
  });
}
