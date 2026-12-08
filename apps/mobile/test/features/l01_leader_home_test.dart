import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_mobile/features/leader/l01_leader_home_screen.dart';
import 'package:kuralvi_mobile/features/leader/l02_voice_intake_screen.dart';
import 'package:kuralvi_mobile/features/leader/l06_order_detail_screen.dart';
import 'package:kuralvi_mobile/features/leader/l12_orders_list_screen.dart';
import 'package:kuralvi_mobile/features/leader/l15_announcements_screen.dart';
import 'package:kuralvi_mobile/features/leader/l19_payments_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

final class _RecordingTtsDriver implements TtsDriver {
  final List<String> spoken = <String>[];

  @override
  Future<List<Map<String, String>>> getVoices() async => const [
    {'name': 'en-in-x-eng-local', 'locale': 'en-IN'},
  ];

  @override
  Future<bool> isLanguageAvailable(String locale) async => true;

  @override
  Future<void> setLanguage(String locale) async {}

  @override
  Future<void> setSpeechRate(double rate) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
  }

  @override
  Future<void> stop() async {}
}

ProviderContainer _leaderContainer({
  required DateTime now,
  required _RecordingTtsDriver ttsDriver,
  KuralviRepository? repo,
  Locale locale = const Locale('en'),
  bool online = true,
}) {
  final mockRepo =
      repo ??
      MockKuralviRepository(
        store: InMemorySnapshotStore(),
        nowProvider: () => now,
      );
  return ProviderContainer(
    overrides: [
      nowProvider.overrideWithValue(() => now),
      activeProfileProvider.overrideWith(
        (ref) => const ActiveProfile(
          id: 'mem_kavitha',
          name: 'Kavitha R',
          role: Role.leader,
        ),
      ),
      localeProvider.overrideWith((ref) => locale),
      onlineConnectivityProvider.overrideWith((ref) => online),
      kuralviRepositoryProvider.overrideWithValue(mockRepo),
      ttsEngineProvider.overrideWithValue(DeviceTtsEngine(driver: ttsDriver)),
    ],
  );
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 6, 10);

  group('L01LeaderHomeScreen rebuilt dashboard', () {
    testWidgets(
      'displays repository seed metrics, overlap greeting, worst delay, '
      'active orders, quick actions, recent activity, and TTS summary',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final ttsDriver = _RecordingTtsDriver();
        final container = _leaderContainer(now: fixedNow, ttsDriver: ttsDriver);
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            key: const ValueKey('l01_seed_scope'),
            container: container,
            child: const KuralviMobileApp(
              key: ValueKey('l01_seed_app'),
              initialLocation: '/l/home',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Brand header + warm cream greeting card + legacy removals
        expect(find.byType(L01LeaderHomeScreen), findsOneWidget);
        expect(find.text('Kuralvi'), findsOneWidget);
        expect(find.byKey(const Key('l01_greeting_card')), findsOneWidget);
        expect(find.text('Vanakkam, Kavitha! 👋'), findsOneWidget);
        expect(find.text('Mullai SHG'), findsOneWidget);
        expect(find.text('Perur, Tamil Nadu'), findsOneWidget);
        expect(find.byType(GreetingCard), findsNothing);
        expect(find.textContaining('Roadmap Modules'), findsNothing);
        expect(find.text('Demo Simulation Menu (Debug)'), findsNothing);
        expect(find.byType(OfflineBanner), findsNothing);

        // Priority money card + 3-up compact metric strip
        expect(find.byKey(const Key('l01_pay_members')), findsOneWidget);
        expect(find.text('Pending Payments'), findsOneWidget);
        expect(find.text('₹10,190'), findsOneWidget);
        final payoutText = tester.widget<Text>(find.text('₹10,190'));
        expect(payoutText.style?.color, KuralviColors.danger);
        expect(find.byKey(const Key('l01_stat_active_orders')), findsOneWidget);
        expect(find.text('Active orders'), findsWidgets);
        expect(find.byKey(const Key('l01_stat_members')), findsOneWidget);
        expect(find.text('Total members'), findsOneWidget);
        expect(find.byKey(const Key('l01_stat_revenue')), findsOneWidget);
        expect(find.text('Revenue'), findsOneWidget);
        expect(find.text('₹36,000'), findsOneWidget);

        // Speak to your SHG Assistant hero card
        expect(find.byKey(const Key('l01_voice_hero_card')), findsOneWidget);
        expect(find.text('Speak to your SHG Assistant'), findsOneWidget);

        // 5-tab bottom bar (Home, Orders, Members, Payments, More)
        expect(find.text('More'), findsOneWidget);

        // Needs you alert for Selvi P.
        await tester.scrollUntilVisible(
          find.byKey(const Key('l01_needs_you_alert')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Needs you'), findsOneWidget);
        expect(
          find.text('Selvi P. is 20 bags behind on Jute Bags'),
          findsOneWidget,
        );
        expect(find.text('Review'), findsAtLeastNWidgets(1));

        // Speaker button speaks expected summary
        await tester.tap(find.byType(ReadAloudButton));
        await tester.pump();
        expect(
          ttsDriver.spoken.last,
          'Selvi needs help with 20 bags. You owe 6 members 10,190 rupees. '
          '2 orders are active.',
        );

        await tester.scrollUntilVisible(
          find.byKey(const Key('l01_order_ORD-0109')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.textContaining(
            '205 of 500 bags, 10 days left',
            skipOffstage: false,
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('24 of 200', skipOffstage: false),
          findsOneWidget,
        );

        await tester.scrollUntilVisible(
          find.byKey(const Key('l01_qa_announce')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('New Order'), findsNothing);
        expect(find.text('Assign work'), findsOneWidget);
        expect(find.text('Record payment'), findsOneWidget);
        expect(find.text('Send announcement'), findsOneWidget);
        expect(find.text('Record for a member'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('ORD-0109 created by voice'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Kalyani reported 10 bags'), findsOneWidget);
        expect(find.text('Payment ₹4,200 to Meena'), findsOneWidget);
        expect(find.text('ORD-0109 created by voice'), findsOneWidget);
        expect(find.text('5 h ago'), findsOneWidget);
        expect(find.text('2 d ago'), findsOneWidget);
        expect(find.text('3 d ago'), findsOneWidget);
      },
    );

    testWidgets('navigates cleanly from tiles, alerts, voice hero, and shows '
        'OfflineBanner only when offline', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ttsDriver = _RecordingTtsDriver();
      final container = _leaderContainer(
        now: fixedNow,
        ttsDriver: ttsDriver,
        online: false,
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          key: const ValueKey('l01_nav_scope'),
          container: container,
          child: const KuralviMobileApp(
            key: ValueKey('l01_nav_app'),
            initialLocation: '/l/home',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OfflineBanner), findsOneWidget);

      // 5 bottom tabs visible
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Orders'), findsOneWidget);
      expect(find.text('Members'), findsOneWidget);
      expect(find.text('Payments'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);

      // Voice hero -> Voice Intake
      await tester.tap(find.byKey(const Key('l01_voice_hero_card')));
      await tester.pumpAndSettle();
      expect(find.byType(L02VoiceIntakeScreen), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
      await tester.pumpAndSettle();

      // Review opens the Progress tab of the delayed order
      await tester.scrollUntilVisible(
        find.byKey(const Key('l01_needs_you_alert')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Review').first),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review').first);
      await tester.pumpAndSettle();
      expect(find.byType(L06OrderDetailScreen), findsOneWidget);
      expect(find.textContaining('Jute Bags'), findsAtLeastNWidgets(1));
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
      await tester.pumpAndSettle();

      // Bell opens Announcements
      await tester.tap(find.byIcon(Icons.notifications_none_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(L15AnnouncementsScreen), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
      await tester.pumpAndSettle();

      // Pending Payments tile opens the Payments tab filtered to Due
      await tester.scrollUntilVisible(
        find.byKey(const Key('l01_pay_members')),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('l01_pay_members'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('l01_pay_members')));
      await tester.pumpAndSettle();
      expect(find.byType(L19PaymentsScreen), findsOneWidget);

      // Return to the Home tab
      await tester.tap(find.text('Home').last);
      await tester.pumpAndSettle();
      expect(find.byType(L01LeaderHomeScreen), findsOneWidget);

      // See all -> Orders
      await tester.scrollUntilVisible(
        find.byKey(const Key('l01_order_ORD-0108')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('See all').first),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('See all').first);
      await tester.pumpAndSettle();
      expect(find.byType(L12OrdersListScreen), findsOneWidget);
    });

    testWidgets('shows All orders on track ✓ when zero alerts exist', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = MockKuralviRepository(
        store: InMemorySnapshotStore(),
        nowProvider: () => fixedNow,
      );
      // Bring Lakshmi (+10), Revathi (+15), Selvi (+20) up to expected Day 10
      await repo.addProgress('ORD-0108', 'mem_lakshmi', 10, 'caught up');
      await repo.addProgress('ORD-0108', 'mem_revathi', 15, 'caught up');
      await repo.addProgress('ORD-0108', 'mem_selvi', 20, 'caught up');

      final ttsDriver = _RecordingTtsDriver();
      final container = _leaderContainer(
        now: fixedNow,
        ttsDriver: ttsDriver,
        repo: repo,
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          key: const ValueKey('l01_ontrack_scope'),
          container: container,
          child: const KuralviMobileApp(
            key: ValueKey('l01_ontrack_app'),
            initialLocation: '/l/home',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Needs you'), findsNothing);
      expect(find.byKey(const Key('l01_needs_you_alert')), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const Key('l01_all_on_track')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Everything is on track'), findsOneWidget);
    });

    testWidgets(
      'renders cleanly in Tamil at 200% text scale and clears the centre mic',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final ttsDriver = _RecordingTtsDriver();
        final container = _leaderContainer(
          now: fixedNow,
          ttsDriver: ttsDriver,
          locale: const Locale('ta'),
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            key: const ValueKey('l01_ta_scope'),
            container: container,
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(360, 800),
                textScaler: TextScaler.linear(2),
              ),
              child: KuralviMobileApp(
                key: ValueKey('l01_ta_app'),
                initialLocation: '/l/home',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('வணக்கம், Kavitha! 👋'), findsOneWidget);

        // Scroll all the way to the bottom and verify nothing overflows and the
        // last activity sits cleanly above the notched bottom nav & centre FAB
        await tester.scrollUntilVisible(
          find.text('ORD-0109 created by voice'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        final scrollableState = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        scrollableState.position.jumpTo(
          scrollableState.position.maxScrollExtent,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final lastItemBox = tester.getRect(
          find.text('ORD-0109 created by voice'),
        );
        final navBarBox = tester.getRect(find.byType(BottomAppBar));
        expect(lastItemBox.bottom, lessThanOrEqualTo(navBarBox.top));
      },
    );
  });
}
