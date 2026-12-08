import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_mobile/features/leader/l01_leader_home_screen.dart';
import 'package:kuralvi_mobile/features/leader/l06_order_detail_screen.dart';
import 'package:kuralvi_mobile/features/leader/l12_orders_list_screen.dart';
import 'package:kuralvi_mobile/features/leader/l19_payments_screen.dart';
import 'package:kuralvi_mobile/features/member/m03_home_screen.dart';
import 'package:kuralvi_mobile/features/member/m04_report_progress_screen.dart';
import 'package:kuralvi_mobile/features/member/m05_my_work_screen.dart';
import 'package:kuralvi_mobile/features/member/m10_messages_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

import '../helpers/fake_voice.dart';

final _now = DateTime.utc(2026, 12, 6, 9);
var _pumpSeq = 0;

Future<void> _pump(
  WidgetTester tester, {
  required Role role,
  required String location,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final db = KuralviDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  final isLeader = role == Role.leader;
  final container = ProviderContainer(
    overrides: [
      activeProfileProvider.overrideWith(
        (ref) => ActiveProfile(
          id: isLeader ? 'mem_kavitha' : 'mem_meena',
          name: isLeader ? 'Kavitha R' : 'Meena K',
          role: role,
        ),
      ),
      localeProvider.overrideWith((ref) => const Locale('en')),
      nowProvider.overrideWithValue(() => _now),
      kuralviRepositoryProvider.overrideWithValue(
        MockKuralviRepository(nowProvider: () => _now),
      ),
      appDbProvider.overrideWithValue(db),
      localSttEngineProvider.overrideWithValue(FakeSttEngine('ok')),
      voiceRecorderFactoryProvider.overrideWithValue(fakeVoiceRecorder),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(390, 844)),
        child: KuralviMobileApp(
          key: ValueKey('flow_${++_pumpSeq}'),
          initialLocation: location,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _systemBack(WidgetTester tester) async {
  unawaited(tester.binding.handlePopRoute());
  await tester.pumpAndSettle();
}

void main() {
  group('Role guards', () {
    testWidgets('member cannot open leader payments', (tester) async {
      await _pump(tester, role: Role.member, location: '/l/payments');
      expect(find.byType(L19PaymentsScreen), findsNothing);
      expect(find.byType(M03HomeScreen), findsOneWidget);
    });

    testWidgets('leader cannot open member work', (tester) async {
      await _pump(tester, role: Role.leader, location: '/m/work');
      expect(find.byType(M05MyWorkScreen), findsNothing);
      expect(find.byType(L01LeaderHomeScreen), findsOneWidget);
    });
  });

  group('Back behaviour', () {
    testWidgets('order opened from Home returns to Home', (tester) async {
      await _pump(tester, role: Role.leader, location: '/l/home');
      final row = find.byKey(const Key('l01_order_ORD-0108'));
      await tester.scrollUntilVisible(
        row,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(L06OrderDetailScreen), findsOneWidget);

      await _systemBack(tester);
      expect(find.byType(L01LeaderHomeScreen), findsOneWidget);
    });

    testWidgets('order detail back lands on the Orders list', (tester) async {
      await _pump(
        tester,
        role: Role.leader,
        location: '/l/orders/ORD-0108?tab=allocation',
      );
      await _systemBack(tester);
      expect(find.byType(L12OrdersListScreen), findsOneWidget);
    });

    testWidgets('back on a non-Home tab root goes to Home', (tester) async {
      await _pump(tester, role: Role.leader, location: '/l/orders');
      expect(find.byType(L12OrdersListScreen), findsOneWidget);
      await _systemBack(tester);
      expect(find.byType(L01LeaderHomeScreen), findsOneWidget);
    });

    testWidgets('back on Home leaves the app with no exit dialog', (
      tester,
    ) async {
      await _pump(tester, role: Role.leader, location: '/l/home');
      await _systemBack(tester);
      // Material 3: back never asks for confirmation.
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Exit Kuralvi?'), findsNothing);
    });

    testWidgets(
      'member notification deep links land on Home on back and top-bar Home',
      (tester) async {
        for (final loc in const [
          '/m/work',
          '/m/work/ORD-0108/report',
          '/m/earnings',
          '/m/messages',
          '/m/messages/msg_meena_paid',
          '/m/me',
        ]) {
          await _pump(tester, role: Role.member, location: loc);
          expect(find.text('Home'), findsOneWidget);
          await _systemBack(tester);
          expect(
            find.byType(M03HomeScreen),
            findsOneWidget,
            reason: 'System back from $loc did not land on Home',
          );

          await _pump(tester, role: Role.member, location: loc);
          await tester.tap(find.byKey(const Key('header_back_home')));
          await tester.pumpAndSettle();
          expect(
            find.byType(M03HomeScreen),
            findsOneWidget,
            reason: 'Top-bar Home from $loc did not land on Home',
          );
        }
      },
    );

    testWidgets('member depth-2 navigation pops one level back to Messages, '
        'then back to Home', (tester) async {
      await _pump(tester, role: Role.member, location: '/m/home');
      await tester.ensureVisible(find.byKey(const Key('m03_row_messages')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('m03_row_messages')));
      await tester.pumpAndSettle();
      expect(find.byType(M10MessagesScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('m10_msg_msg_meena_paid')));
      await tester.pumpAndSettle();
      expect(find.byType(M10MessageDetailScreen), findsOneWidget);

      await _systemBack(tester);
      expect(find.byType(M10MessagesScreen), findsOneWidget);

      await _systemBack(tester);
      expect(find.byType(M03HomeScreen), findsOneWidget);

      await _systemBack(tester);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  group('Centre mic', () {
    testWidgets('member Home voice button opens Report, back lands on Home', (
      tester,
    ) async {
      await _pump(tester, role: Role.member, location: '/m/home');
      // No centre mic on the member side
      expect(find.byType(VoiceOrb), findsNothing);
      await tester.tap(find.byKey(const Key('m03_tell_work')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(M04ReportProgressScreen), findsOneWidget);
      expect(find.byType(VoiceOrb), findsOneWidget);

      await _systemBack(tester);
      expect(find.byType(M03HomeScreen), findsOneWidget);
    });

    testWidgets('leader voice card opens voice order and close returns Home', (
      tester,
    ) async {
      await _pump(tester, role: Role.leader, location: '/l/home');
      await tester.tap(find.byKey(const Key('l01_voice_hero_card')));
      await tester.pumpAndSettle();
      expect(find.text('SHG Assistant'), findsOneWidget);

      await tester.tap(find.byKey(const Key('l02_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(L01LeaderHomeScreen), findsOneWidget);
    });
  });
}
