import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_mobile/features/member/m03_home_screen.dart';
import 'package:kuralvi_mobile/features/member/m04_report_progress_screen.dart';
import 'package:kuralvi_mobile/features/member/m05_my_work_screen.dart';
import 'package:kuralvi_mobile/features/member/m06_my_earnings_screen.dart';
import 'package:kuralvi_mobile/features/member/m10_messages_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

import '../helpers/fake_voice.dart';

ProviderContainer _makeContainer({
  required DateTime fixedNow,
  required KuralviDatabase db,
  MockKuralviRepository? repo,
  String profileId = 'mem_meena',
  String profileName = 'Meena K',
  bool online = true,
  Locale locale = const Locale('en'),
  SyncVisualState syncState = SyncVisualState.synced,
  Future<bool> Function(String phone)? onDial,
  String? sttTranscript,
}) {
  final effectiveRepo =
      repo ?? MockKuralviRepository(nowProvider: () => fixedNow);
  return ProviderContainer(
    overrides: [
      activeProfileProvider.overrideWith(
        (ref) =>
            ActiveProfile(id: profileId, name: profileName, role: Role.member),
      ),
      localeProvider.overrideWith((ref) => locale),
      nowProvider.overrideWithValue(() => fixedNow),
      kuralviRepositoryProvider.overrideWithValue(effectiveRepo),
      appDbProvider.overrideWithValue(db),
      onlineConnectivityProvider.overrideWith((ref) => online),
      syncStateProvider.overrideWith((ref) => syncState),
      if (onDial != null) phoneDialerProvider.overrideWithValue(onDial),
      if (sttTranscript != null) ...[
        localSttEngineProvider.overrideWithValue(FakeSttEngine(sttTranscript)),
        voiceRecorderFactoryProvider.overrideWithValue(fakeVoiceRecorder),
      ],
    ],
  );
}

Widget _app(ProviderContainer c, {double scale = 1, Key? appKey}) =>
    UncontrolledProviderScope(
      container: c,
      child: MediaQuery(
        data: MediaQueryData(
          size: const Size(360, 720),
          textScaler: TextScaler.linear(scale),
        ),
        child: KuralviMobileApp(key: appKey, initialLocation: '/m/home'),
      ),
    );

void main() {
  final fixedNow = DateTime.utc(2026, 12, 6, 9);

  Future<ProviderContainer> open(
    WidgetTester tester, {
    String profileId = 'mem_meena',
    String name = 'Meena K',
    bool online = true,
    Locale locale = const Locale('en'),
    double scale = 1,
    Future<bool> Function(String phone)? onDial,
    String? sttTranscript,
    MockKuralviRepository? repo,
    KuralviDatabase? existingDb,
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = existingDb ?? KuralviDatabase(NativeDatabase.memory());
    if (existingDb == null) addTearDown(db.close);
    final c = _makeContainer(
      fixedNow: fixedNow,
      db: db,
      repo: repo,
      profileId: profileId,
      profileName: name,
      online: online,
      locale: locale,
      syncState: online ? SyncVisualState.synced : SyncVisualState.savedLocally,
      onDial: onDial,
      sttTranscript: sttTranscript,
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, scale: scale));
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets(
    'Home fits on 360x720 at 100% scale with no scrolling, no nav bar, '
    'and speaks amounts in words',
    (tester) async {
      final c = await open(tester);

      expect(find.text('Kuralvi'), findsOneWidget);
      expect(find.text('Vanakkam, Meena! 👋'), findsOneWidget);
      expect(find.text('Mullai SHG'), findsOneWidget);
      expect(find.text('My Work'), findsOneWidget);
      expect(find.text('(60 of 120 bags)'), findsOneWidget);
      expect(find.text('Say my work'), findsOneWidget);
      expect(find.text('My Earnings'), findsOneWidget);
      expect(find.text('₹4,200'), findsOneWidget);
      expect(find.text('Messages (2 new)'), findsOneWidget);
      expect(find.textContaining('ORD-0108'), findsNothing);
      expect(find.text('Call Kavitha'), findsOneWidget);
      expect(find.text('Saved on this phone'), findsOneWidget);

      // Everything including Call Kavitha and status fits inside 360x720
      expect(
        tester.getBottomRight(find.byKey(const Key('m03_status'))).dy,
        lessThanOrEqualTo(720),
      );

      // Low-literacy aids: bag pictures + light on My work, rupee notes on
      // My money, and the fixed mic + helper bar at the bottom.
      expect(find.byKey(const Key('bag_progress_view')), findsOneWidget);
      expect(find.byKey(const Key('work_light_green')), findsOneWidget);
      expect(find.byKey(const Key('rupee_notes_view')), findsOneWidget);
      expect(find.byKey(const Key('rupee_note_500')), findsOneWidget);
      expect(find.byKey(const Key('member_mic_btn')), findsOneWidget);
      expect(find.byKey(const Key('member_call_helper_btn')), findsOneWidget);

      // No leader bottom tabs, centre orb or drawer on the member side
      expect(find.byType(BottomAppBar), findsNothing);
      expect(find.byType(VoiceOrb), findsNothing);
      expect(find.byType(Drawer), findsNothing);

      // Never autoplay TTS on open when readHomeAloud is off (default)
      expect(c.read(lastSpokenTextProvider), isNull);

      // Listen reads Home aloud
      await tester.tap(find.byKey(const Key('m03_listen')));
      await tester.pump();
      expect(
        c.read(lastSpokenTextProvider),
        'Vanakkam Meena. Jute Bags. 60 of 120 bags done. 10 days left. '
        'You received four thousand two hundred rupees.',
      );

      // Long-press a tile reads it aloud with rupee amount in words
      await tester.longPress(find.byKey(const Key('m03_row_money')));
      await tester.pump();
      expect(
        c.read(lastSpokenTextProvider),
        'My Earnings, four thousand two hundred rupees',
      );
    },
  );

  testWidgets('Every spoke opens from Home and Home button returns', (
    tester,
  ) async {
    await open(tester);

    final spokes = <Key, Type>{
      const Key('m03_row_money'): M06MyEarningsScreen,
      const Key('m03_row_messages'): M10MessagesScreen,
      const Key('m03_today_details'): M05MyWorkScreen,
    };
    for (final e in spokes.entries) {
      await tester.ensureVisible(find.byKey(e.key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(e.key));
      await tester.pumpAndSettle();
      expect(find.byType(e.value), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      await tester.tap(find.byKey(const Key('header_back_home')));
      await tester.pumpAndSettle();
      expect(find.byType(M03HomeScreen), findsOneWidget);
    }
  });

  testWidgets(
    'End-to-end 20 bags flow: Home -> Report Progress -> auto-listen -> '
    'Yes, save -> Done -> Home shows (80 of 120 bags)',
    (tester) async {
      await open(tester, sttTranscript: 'இன்னைக்கு 20 பை முடிச்சேன்');

      await tester.tap(find.byKey(const Key('m03_tell_work')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(M04ReportProgressScreen), findsOneWidget);
      // 600ms "Listening…" cue immediately shown before auto-listen fires
      expect(find.text('Listening…'), findsOneWidget);

      // Advance past 600ms auto-listen delay + fake recorder silence timeout
      await tester.pump(const Duration(milliseconds: 650));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('m04_confirm_card')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(M04ReportProgressScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('20 bags today, 60 → 80'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('m04_save_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('m04_save_btn')));
      await tester.pumpAndSettle();

      expect(
        find.text('Saved. 80 of 120 bags done. Well done, Meena.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('m04_done_btn')));
      await tester.pumpAndSettle();

      expect(find.byType(M03HomeScreen), findsOneWidget);
      expect(find.text('(80 of 120 bags)'), findsOneWidget);
    },
  );

  testWidgets('Call Kavitha opens confirm sheet and invokes dialer', (
    tester,
  ) async {
    String? dialed;
    await open(
      tester,
      onDial: (phone) async {
        dialed = phone;
        return true;
      },
    );

    await tester.ensureVisible(find.byKey(const Key('m03_row_call')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('m03_row_call')));
    await tester.pumpAndSettle();
    expect(find.text('Call Kavitha?'), findsOneWidget);
    expect(find.text('+91 98422 10001'), findsOneWidget);

    await tester.tap(find.byKey(const Key('m03_call_confirm_btn')));
    await tester.pumpAndSettle();
    expect(dialed, '+91 98422 10001');
  });

  testWidgets('Call my helper lists the leader and the Digital Sakhi', (
    tester,
  ) async {
    String? dialed;
    await open(
      tester,
      onDial: (phone) async {
        dialed = phone;
        return true;
      },
    );
    await tester.tap(find.byKey(const Key('member_call_helper_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('helper_sheet')), findsOneWidget);
    expect(find.byKey(const Key('helper_call_mem_kavitha')), findsOneWidget);
    expect(find.byKey(const Key('helper_call_mem_lakshmi')), findsOneWidget);
    await tester.tap(find.byKey(const Key('helper_call_mem_kavitha')));
    await tester.pumpAndSettle();
    expect(dialed, '+91 98422 10001');
  });

  testWidgets('Mic in the bottom bar opens voice capture', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('member_mic_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('m05_stop_button')), findsOneWidget);
  });

  testWidgets('Offline shows Will send when online', (tester) async {
    await open(tester, online: false);
    expect(find.text('Will send when online'), findsOneWidget);
    expect(find.text('Saved on this phone'), findsNothing);
  });

  testWidgets('No work shows a gentle message and Call Kavitha', (
    tester,
  ) async {
    await open(tester, profileId: 'mem_chitra', name: 'Chitra L');
    expect(find.byKey(const Key('m03_no_work')), findsOneWidget);
    expect(
      find.text('No work yet. Kavitha will send it here.'),
      findsOneWidget,
    );
    expect(find.text('Call Kavitha'), findsOneWidget);
  });

  testWidgets(
    'Avatar opens Me with phone, text size & readHomeAloud persistence, '
    'and log out',
    (tester) async {
      final db = KuralviDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final c1 = await open(tester, existingDb: db);
      await tester.tap(find.byKey(const Key('m03_avatar')));
      await tester.pumpAndSettle();
      expect(find.text('Me'), findsWidgets);
      expect(find.text('+91 98422 10002'), findsOneWidget);
      expect(find.text('Text size'), findsOneWidget);
      expect(find.byKey(const Key('m12_logout')), findsOneWidget);

      await tester.tap(find.text('Large'));
      await tester.pumpAndSettle();
      expect(c1.read(appSettingsProvider).textScaleFactor, 1.2);

      await tester.tap(find.byKey(const Key('m12_read_home_switch')));
      await tester.pumpAndSettle();
      expect(c1.read(appSettingsProvider).readHomeAloud, isTrue);

      // Reopen app with the same DB -> text scale & readHomeAloud restored
      final c2 = _makeContainer(fixedNow: fixedNow, db: db);
      addTearDown(c2.dispose);
      await tester.pumpWidget(_app(c2, appKey: const ValueKey('reopen_app')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(c2.read(appSettingsProvider).textScaleFactor, 1.2);
      expect(c2.read(appSettingsProvider).readHomeAloud, isTrue);
    },
  );

  for (final scale in [1.0, 2.0]) {
    for (final loc in [const Locale('en'), const Locale('ta')]) {
      testWidgets(
        'Home renders without overflow at ${scale}x in ${loc.languageCode}',
        (tester) async {
          await open(tester, locale: loc, scale: scale);
          expect(tester.takeException(), isNull);
          expect(find.byType(M03HomeScreen), findsOneWidget);
        },
      );
    }
  }
}
