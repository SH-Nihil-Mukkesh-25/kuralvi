import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_mobile/features/leader/leader_today.dart';

Order _order(String id, List<Allocation> allocations) => Order(
  id: id,
  product: 'Cloth bag',
  productTa: 'துணிப் பை',
  quantity: 100,
  unit: 'bags',
  ratePerUnit: 20,
  buyerName: 'Buyer',
  buyerPricePerUnit: 30,
  createdAt: DateTime(2026, 12),
  deadline: DateTime(2026, 12, 20),
  status: KuralviOrderStatus.active,
  allocations: allocations,
);

ProgressReport _report(String memberId, DateTime at, {int units = 5}) =>
    ProgressReport(
      id: 'pr_${memberId}_${at.millisecondsSinceEpoch}',
      orderId: 'o1',
      memberId: memberId,
      units: units,
      transcript: '',
      reportedAt: at,
    );

void main() {
  group('autoReminderTargets', () {
    final orders = [
      _order('o1', const [
        Allocation(memberId: 'a', assigned: 20, completed: 5),
        Allocation(memberId: 'b', assigned: 20, completed: 5),
        Allocation(memberId: 'c', assigned: 20, completed: 20),
      ]),
    ];

    test('nothing before 6 pm', () {
      expect(
        autoReminderTargets(
          activeOrders: orders,
          reports: const [],
          alreadyReminded: const {},
          nowLocal: DateTime(2026, 12, 6, 17, 59),
        ),
        isEmpty,
      );
    });

    test('after 6 pm, chases members with work left and no report today', () {
      final targets = autoReminderTargets(
        activeOrders: orders,
        reports: [_report('b', DateTime(2026, 12, 6, 11))],
        alreadyReminded: const {},
        nowLocal: DateTime(2026, 12, 6, 18, 5),
      );
      // a: work left, no report -> chase. b: reported today -> skip.
      // c: finished -> skip.
      expect(targets.map((t) => t.memberId), ['a']);
      expect(targets.single.orderId, 'o1');
    });

    test('a report from yesterday does not count as today', () {
      final targets = autoReminderTargets(
        activeOrders: orders,
        reports: [_report('b', DateTime(2026, 12, 5, 20))],
        alreadyReminded: const {},
        nowLocal: DateTime(2026, 12, 6, 19),
      );
      expect(targets.map((t) => t.memberId), ['a', 'b']);
    });

    test('never chases the same member twice on one day', () {
      final now = DateTime(2026, 12, 6, 19);
      final targets = autoReminderTargets(
        activeOrders: [
          ...orders,
          _order('o2', const [
            Allocation(memberId: 'a', assigned: 10),
          ]),
        ],
        reports: const [],
        alreadyReminded: {autoReminderKey(now, 'b')},
        nowLocal: now,
      );
      expect(targets.map((t) => t.memberId), ['a']);
    });
  });

  group('leaderDayEndSummary', () {
    test('English says work done, members behind and money owed in words', () {
      expect(
        leaderDayEndSummary(
          unitsDoneToday: 45,
          membersBehind: 2,
          dueRupees: 4200,
          dueMembers: 3,
          isTa: false,
        ),
        'Today 45 pieces were finished. 2 members are behind. '
        'You owe 3 members four thousand two hundred rupees.',
      );
    });

    test('English says all on track and all paid', () {
      expect(
        leaderDayEndSummary(
          unitsDoneToday: 0,
          membersBehind: 0,
          dueRupees: 0,
          dueMembers: 0,
          isTa: false,
        ),
        'No work reported today yet. Everyone is on track. '
        'All members are paid.',
      );
    });

    test('Tamil summary mentions the counts', () {
      final s = leaderDayEndSummary(
        unitsDoneToday: 45,
        membersBehind: 2,
        dueRupees: 4200,
        dueMembers: 3,
        isTa: true,
      );
      expect(s, contains('இன்று 45'));
      expect(s, contains('2 பேர்'));
      expect(s, contains('3 பேருக்கு'));
    });
  });

  group('Leader home Today card', () {
    Future<ProviderContainer> open(WidgetTester tester, DateTime now) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = ProviderContainer(
        overrides: [
          nowProvider.overrideWithValue(() => now),
          activeProfileProvider.overrideWith(
            (ref) => const ActiveProfile(
              id: 'mem_kavitha',
              name: 'Kavitha R',
              role: Role.leader,
            ),
          ),
          localeProvider.overrideWith((ref) => const Locale('en')),
          onlineConnectivityProvider.overrideWith((ref) => true),
          kuralviRepositoryProvider.overrideWithValue(
            MockKuralviRepository(
              store: InMemorySnapshotStore(),
              nowProvider: () => now,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const KuralviMobileApp(initialLocation: '/l/home'),
        ),
      );
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets(
      'speaks the day-end summary on tap; no auto-chase before 6 pm',
      (tester) async {
        final c = await open(tester, DateTime(2026, 12, 6, 10));
        final btn = find.byKey(const Key('l01_day_summary_btn'));
        await tester.scrollUntilVisible(
          btn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('l01_auto_reminder_note')), findsNothing);
        expect(c.read(autoRemindedProvider), isEmpty);

        await tester.tap(btn);
        await tester.pump();
        expect(c.read(lastSpokenTextProvider), startsWith('Today '));
        expect(c.read(lastSpokenTextProvider), contains('rupees'));
      },
    );

    testWidgets('after 6 pm it chases quiet members once and says so', (
      tester,
    ) async {
      final c = await open(tester, DateTime(2026, 12, 6, 19));
      final note = find.byKey(const Key('l01_auto_reminder_note'));
      await tester.scrollUntilVisible(
        note,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Auto-reminder sent to'), findsOneWidget);
      final sent = c.read(autoRemindedProvider);
      expect(sent, isNotEmpty);

      // Reloading the same day sends nothing new.
      c.read(dataRevisionProvider.notifier).state += 1;
      await tester.pumpAndSettle();
      expect(c.read(autoRemindedProvider), sent);
    });

    testWidgets('Needs you lists the top three alerts', (tester) async {
      await open(tester, DateTime(2026, 12, 6, 10));
      final first = find.byKey(const Key('l01_needs_you_alert'));
      await tester.scrollUntilVisible(
        first,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(first, findsOneWidget);
      expect(find.byKey(const Key('l01_needs_you_alert_1')), findsOneWidget);
    });
  });
}
