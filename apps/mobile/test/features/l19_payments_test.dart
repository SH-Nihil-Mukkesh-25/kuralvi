import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_mobile/features/leader/l19_payments_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

final class _RecordingTtsDriver implements TtsDriver {
  final List<String> spoken = <String>[];

  @override
  Future<List<Map<String, String>>> getVoices() async => const [];

  @override
  Future<bool> isLanguageAvailable(String locale) async => true;

  @override
  Future<void> setLanguage(String locale) async {}

  @override
  Future<void> setSpeechRate(double rate) async {}

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stop() async {}
}

Widget _buildPaymentsApp({
  required DateTime fixedNow,
  MockKuralviRepository? repo,
  KuralviDatabase? db,
  TtsDriver? ttsDriver,
  bool isOnline = true,
  double textScale = 1,
  int? flagMultiplier,
}) {
  final repository = repo ?? MockKuralviRepository(nowProvider: () => fixedNow);
  final database = db ?? KuralviDatabase(NativeDatabase.memory());
  if (db == null) addTearDown(database.close);
  return ProviderScope(
    overrides: [
      activeProfileProvider.overrideWith(
        (ref) => const ActiveProfile(
          id: 'mem_kavitha',
          name: 'Kavitha R',
          role: Role.leader,
        ),
      ),
      localeProvider.overrideWith((ref) => const Locale('en')),
      nowProvider.overrideWithValue(() => fixedNow),
      kuralviRepositoryProvider.overrideWithValue(repository),
      appDbProvider.overrideWithValue(database),
      onlineConnectivityProvider.overrideWith((ref) => isOnline),
      if (flagMultiplier != null)
        payoutFlagMultiplierProvider.overrideWithValue(flagMultiplier),
      if (ttsDriver != null)
        ttsEngineProvider.overrideWithValue(DeviceTtsEngine(driver: ttsDriver)),
    ],
    child: MediaQuery(
      data: MediaQueryData(
        size: const Size(360, 800),
        textScaler: TextScaler.linear(textScale),
      ),
      child: const KuralviMobileApp(initialLocation: '/l/payments'),
    ),
  );
}

void main() {
  final fixedNow = DateTime(2026, 12, 6, 10);

  group('L19PaymentsScreen', () {
    testWidgets(
      'bulk pay skips an unusually large payout and lists it to check first',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = MockKuralviRepository(nowProvider: () => fixedNow);
        // Selvi was paid 1,400 before; 60 more bags makes 4,200 due now.
        await repo.addProgress('ORD-0108', 'mem_selvi', 60, 'test');

        await tester.pumpWidget(
          _buildPaymentsApp(fixedNow: fixedNow, repo: repo, flagMultiplier: 2),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('l19_flagged_box')), findsOneWidget);
        expect(find.textContaining('Selvi P'), findsWidgets);
        expect(find.text('Pay all usual, ₹8,750'), findsOneWidget);

        await tester.tap(find.byKey(const Key('l19_pay_all_due_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('l19_pay_all_confirm')));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        final payments = await repo.getPayments(orderId: 'ORD-0108');
        final selviDue = payments.where(
          (p) => p.memberId == 'mem_selvi' && p.status == PaymentStatus.due,
        );
        expect(selviDue, hasLength(1), reason: 'flagged payout stays due');
        final othersDue = payments.where(
          (p) => p.memberId != 'mem_selvi' && p.status == PaymentStatus.due,
        );
        expect(othersDue, isEmpty);
      },
    );

    testWidgets(
      'renders This order summary, ORD-0108 picker, 5 member rows, and '
      'speaker summary',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tts = _RecordingTtsDriver();
        await tester.pumpWidget(
          _buildPaymentsApp(fixedNow: fixedNow, ttsDriver: tts),
        );
        await tester.pumpAndSettle();

        expect(find.byType(L19PaymentsScreen), findsOneWidget);
        expect(find.text('Payments'), findsWidgets);
        expect(find.text('UPI'), findsNothing);
        expect(find.text('ORD-0108 – Jute Bags'), findsOneWidget);

        // Summary card
        expect(find.text('Total payout'), findsOneWidget);
        expect(find.text('₹35,000'), findsOneWidget);
        expect(find.text('Paid'), findsWidgets);
        expect(find.text('₹5,600'), findsOneWidget);
        expect(find.text('Due now'), findsWidgets);
        expect(find.text('₹8,750'), findsOneWidget);
        expect(find.text('On completion'), findsWidgets);
        expect(find.text('₹20,650'), findsOneWidget);

        // Pay all due button
        expect(find.text('Pay all due, ₹8,750'), findsOneWidget);

        // Member rows
        expect(find.text('Meena K'), findsOneWidget);
        expect(find.text('₹4,200'), findsOneWidget);
        expect(find.text('Lakshmi S'), findsOneWidget);
        expect(find.text('₹2,800'), findsOneWidget);

        // Speaker button reads summary
        await tester.tap(find.byType(ReadAloudButton));
        await tester.pump();
        expect(
          tts.spoken.last,
          'You owe 6 members 10,190 rupees. 5,600 rupees paid for Jute Bags.',
        );
      },
    );

    testWidgets(
      'paying Lakshmi via mock UPI updates Due now to ₹5,950 and Pending '
      'Payouts to ₹7,390',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = MockKuralviRepository(nowProvider: () => fixedNow);
        await tester.pumpWidget(
          _buildPaymentsApp(fixedNow: fixedNow, repo: repo),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('l19_pay_now_mem_lakshmi')),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const Key('l19_pay_now_mem_lakshmi')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('l19_pay_now_mem_lakshmi')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('l19_upi_sheet')), findsOneWidget);
        expect(find.textContaining('laksh••@okaxis'), findsOneWidget);
        expect(find.text('₹2,800'), findsWidgets);

        await tester.tap(find.byKey(const Key('l19_upi_pay_btn')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Sending ₹2,800'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 1400));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('l19_upi_success')), findsOneWidget);
        expect(find.textContaining('KRV2612'), findsOneWidget);
        expect(find.text('₹2,800 sent to Lakshmi S.'), findsOneWidget);

        await tester.tap(find.byKey(const Key('l19_upi_done_btn')));
        await tester.pumpAndSettle();

        // Scroll back to top so Summary card is visible, verify ₹5,950
        await tester.drag(find.byType(ListView).first, const Offset(0, 900));
        await tester.pumpAndSettle();
        expect(find.text('₹5,950'), findsOneWidget);
        expect(find.text('Pay all due, ₹5,950'), findsOneWidget);
        expect(await repo.getPendingPayoutsTotal(), 7390);
      },
    );

    testWidgets(
      'offline payment queues with Will pay when online pill and writes op_log',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = KuralviDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        await tester.pumpWidget(
          _buildPaymentsApp(fixedNow: fixedNow, db: db, isOnline: false),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('l19_pay_now_mem_lakshmi')),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const Key('l19_pay_now_mem_lakshmi')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('l19_pay_now_mem_lakshmi')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('l19_upi_pay_btn')));
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pumpAndSettle();

        expect(find.text('Will pay when online'), findsOneWidget);
        final ops = await db.getAllOps();
        expect(
          ops.any((op) => op.entity == 'payment' && op.state == 'queued'),
          isTrue,
        );
      },
    );

    testWidgets(
      'All payments filters Due/Paid and Ledger displays buyer inflows + running balance',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_buildPaymentsApp(fixedNow: fixedNow));
        await tester.pumpAndSettle();

        // All payments tab
        await tester.tap(find.text('All payments'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Due 6'));
        await tester.pumpAndSettle();
        expect(find.text('Waiting to be paid'), findsOneWidget);
        expect(find.text('Lakshmi S'), findsOneWidget);
        expect(find.text('Meena K'), findsNothing);

        // Ledger tab
        await tester.tap(find.text('Ledger'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('l19_ledger_month_card')), findsOneWidget);
        expect(find.text('December 2026'), findsOneWidget);
        // Buyer income landed on 30 Nov, so step back one month
        await tester.tap(find.byKey(const Key('l19_month_prev')));
        await tester.pumpAndSettle();
        expect(find.text('November 2026'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Coimbatore Medicals'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Coimbatore Medicals'), findsOneWidget);
        expect(find.text('+₹36,000'), findsWidgets);
        expect(find.text('Buyer'), findsWidgets);
      },
    );

    testWidgets('renders cleanly at 200% text scale', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _buildPaymentsApp(fixedNow: fixedNow, textScale: 2),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
