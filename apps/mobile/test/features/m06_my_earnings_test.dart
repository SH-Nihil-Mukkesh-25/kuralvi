import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';

ProviderContainer _makeContainer({
  required DateTime fixedNow,
  required KuralviDatabase db,
  String profileId = 'mem_meena',
  String profileName = 'Meena K',
}) {
  final repo = MockKuralviRepository(nowProvider: () => fixedNow);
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
    ],
  );
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 6, 9);

  testWidgets('Meena sees My Earnings hero, no autoplay, speakable rows, '
      'calculation, and receipt sheet', (tester) async {
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = _makeContainer(fixedNow: fixedNow, db: db);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: KuralviMobileApp(initialLocation: '/m/earnings'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Never autoplay on open
    expect(container.read(lastSpokenTextProvider), isNull);

    expect(find.text('My Earnings'), findsOneWidget);
    expect(find.text('₹4,200 received'), findsOneWidget);
    expect(find.text('₹4,200 more when you finish'), findsOneWidget);
    expect(find.text('Total earned so far: ₹18,750'), findsOneWidget);

    // Expand "How it is calculated"
    final calcToggle = find.byKey(const Key('m06_calc_toggle'));
    await tester.tap(calcToggle);
    await tester.pumpAndSettle();
    expect(find.text('₹70 × 60 = ₹4,200'), findsOneWidget);
    expect(find.text('₹30 × 100 = ₹3,000'), findsOneWidget);
    expect(find.text('₹70 × 165 = ₹11,550'), findsOneWidget);

    // Speak a payment row (amount spoken in words)
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('m06_pay_speak_pay_0108_meena')));
    await tester.pump();
    expect(
      container.read(lastSpokenTextProvider),
      'Jute Bags. four thousand two hundred rupees, Paid.',
    );

    // Tap row -> receipt sheet
    final payRow = find.byKey(const Key('m06_pay_row_pay_0108_meena'));
    await tester.tap(payRow);
    await tester.pumpAndSettle();

    expect(find.text('Payment receipt'), findsOneWidget);
    expect(find.text('UPI-PAY_0108_MEENA'), findsOneWidget);
    await tester.tap(find.byKey(const Key('m06_receipt_speak_btn')));
    await tester.pump();
    expect(
      container.read(lastSpokenTextProvider),
      contains('four thousand two hundred rupees Paid'),
    );
    expect(
      container.read(lastSpokenTextProvider),
      contains('UPI-PAY_0108_MEENA'),
    );
  });

  testWidgets('New member sees ₹0 card and EmptyState instead of blank page', (
    tester,
  ) async {
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = _makeContainer(
      fixedNow: fixedNow,
      db: db,
      profileId: 'mem_chitra',
      profileName: 'Chitra L',
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: KuralviMobileApp(initialLocation: '/m/earnings'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('₹0 received'), findsOneWidget);
    expect(
      find.text(
        'No payments yet. When you finish work, your money shows here.',
      ),
      findsOneWidget,
    );
  });
}
