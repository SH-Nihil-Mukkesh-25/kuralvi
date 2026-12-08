import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

import '../helpers/fake_voice.dart';

ProviderContainer _makeContainer({
  required DateTime fixedNow,
  required KuralviDatabase db,
  required MockKuralviRepository repo,
  String profileId = 'mem_meena',
  String profileName = 'Meena K',
  bool online = true,
  String sttTranscript = 'இன்னைக்கு 20 பை முடிச்சேன்',
}) {
  return ProviderContainer(
    overrides: [
      activeProfileProvider.overrideWith(
        (ref) =>
            ActiveProfile(id: profileId, name: profileName, role: Role.member),
      ),
      localeProvider.overrideWith((ref) => const Locale('en')),
      nowProvider.overrideWithValue(() => fixedNow),
      kuralviRepositoryProvider.overrideWithValue(repo),
      appDbProvider.overrideWithValue(db),
      onlineConnectivityProvider.overrideWith((ref) => online),
      localSttEngineProvider.overrideWithValue(FakeSttEngine(sttTranscript)),
      voiceRecorderFactoryProvider.overrideWithValue(fakeVoiceRecorder),
    ],
  );
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 6, 9);

  testWidgets('Voice mode parses Tamil speech, shows Yes save / Say again, '
      'saves 60 -> 80, and shows calm confirmation', (tester) async {
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MockKuralviRepository(nowProvider: () => fixedNow);
    final container = _makeContainer(fixedNow: fixedNow, db: db, repo: repo);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: KuralviMobileApp(initialLocation: '/m/work/ORD-0108/report'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('For: Jute Bags · 60 / 120 done'), findsOneWidget);
    final orb = tester.widget<VoiceOrb>(find.byType(VoiceOrb));
    expect(orb.size, 96);
    expect(find.byKey(const Key('m04_mode_switch')), findsOneWidget);
    expect(find.text('Voice'), findsOneWidget);
    expect(find.text('Type'), findsOneWidget);

    await tapMicAndSettle(tester, find.byKey(const Key('m04_voice_mic_btn')));

    await tester.drag(find.byType(ListView).first, const Offset(0, -350));
    await tester.pumpAndSettle();

    expect(find.text('You said — correct?'), findsOneWidget);
    expect(find.text('20 bags today, 60 → 80'), findsOneWidget);
    expect(find.byKey(const Key('m04_save_btn')), findsOneWidget);
    expect(find.byKey(const Key('m04_say_again_btn')), findsOneWidget);
    expect(
      container.read(lastSpokenTextProvider),
      'You said 20 bags. Total 80. Correct?',
    );

    final saveBtn = find.byKey(const Key('m04_save_btn'));
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    // Calm full-screen confirmation with the spoken sentence
    expect(find.byKey(const Key('m04_done')), findsOneWidget);
    expect(
      find.text('Saved. 80 of 120 bags done. Well done, Meena.'),
      findsOneWidget,
    );

    final updatedOrder = await repo.getOrder('ORD-0108');
    final meenaAlloc = updatedOrder!.allocations.firstWhere(
      (a) => a.memberId == 'mem_meena',
    );
    expect(meenaAlloc.completed, 80);
  });

  testWidgets('Recognition failure never pre-fills text and asks to retry', (
    tester,
  ) async {
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MockKuralviRepository(nowProvider: () => fixedNow);
    final container = _makeContainer(
      fixedNow: fixedNow,
      db: db,
      repo: repo,
      sttTranscript: '',
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: KuralviMobileApp(initialLocation: '/m/work/ORD-0108/report'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapMicAndSettle(tester, find.byKey(const Key('m04_voice_mic_btn')));

    expect(
      find.text("I couldn't hear that. Please try again or type the number."),
      findsOneWidget,
    );
    expect(find.byKey(const Key('m04_confirm_card')), findsNothing);
    expect(find.textContaining('இன்னைக்கு 20 பை முடிச்சேன்'), findsNothing);
  });

  testWidgets('Say again clears confirmation and re-listens', (tester) async {
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MockKuralviRepository(nowProvider: () => fixedNow);
    final container = _makeContainer(fixedNow: fixedNow, db: db, repo: repo);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: KuralviMobileApp(initialLocation: '/m/work/ORD-0108/report'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapMicAndSettle(tester, find.byKey(const Key('m04_voice_mic_btn')));
    expect(find.byKey(const Key('m04_confirm_card')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('m04_say_again_btn')));
    await tapMicAndSettle(tester, find.byKey(const Key('m04_say_again_btn')));
    expect(find.byKey(const Key('m04_confirm_card')), findsOneWidget);
  });

  testWidgets(
    'Type mode stepper (64dp buttons, +1 / long-press +5) and validation',
    (tester) async {
      final db = KuralviDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = MockKuralviRepository(nowProvider: () => fixedNow);
      final container = _makeContainer(fixedNow: fixedNow, db: db, repo: repo);
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MediaQuery(
            data: MediaQueryData(size: Size(390, 844)),
            child: KuralviMobileApp(initialLocation: '/m/work/ORD-0108/report'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Type'));
      await tester.pumpAndSettle();

      final minusSize = tester.getSize(
        find.byKey(const Key('m04_stepper_minus')),
      );
      final plusSize = tester.getSize(
        find.byKey(const Key('m04_stepper_plus')),
      );
      expect(minusSize.width, greaterThanOrEqualTo(64));
      expect(minusSize.height, greaterThanOrEqualTo(64));
      expect(plusSize.width, greaterThanOrEqualTo(64));
      expect(plusSize.height, greaterThanOrEqualTo(64));

      expect(find.text('20'), findsOneWidget);
      await tester.tap(find.byKey(const Key('m04_stepper_plus')));
      await tester.pump();
      expect(find.text('21'), findsOneWidget);

      await tester.longPress(find.byKey(const Key('m04_stepper_minus')));
      await tester.pump();
      expect(find.text('16'), findsOneWidget);

      // Push above remaining (60) -> gentle validation message
      for (var i = 0; i < 9; i++) {
        await tester.longPress(find.byKey(const Key('m04_stepper_plus')));
        await tester.pump();
      }
      expect(find.text('61'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('m04_type_save_btn')));
      await tester.tap(find.byKey(const Key('m04_type_save_btn')));
      await tester.pumpAndSettle();

      expect(
        find.text('You only have 60 bags left. Please enter 60 or less.'),
        findsOneWidget,
      );

      // Step back to 60 and save
      await tester.tap(find.byKey(const Key('m04_stepper_minus')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('m04_type_save_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('m04_done')), findsOneWidget);
      expect(find.textContaining('120 of 120 bags done'), findsOneWidget);
    },
  );

  testWidgets('EmptyState appears when member has no active assignments', (
    tester,
  ) async {
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MockKuralviRepository(nowProvider: () => fixedNow);
    final container = _makeContainer(
      fixedNow: fixedNow,
      db: db,
      repo: repo,
      profileId: 'mem_chitra',
      profileName: 'Chitra L',
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: KuralviMobileApp(initialLocation: '/m/work/ORD-0108/report'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('No work yet. Your leader will send it here.'),
      findsOneWidget,
    );
  });
}
