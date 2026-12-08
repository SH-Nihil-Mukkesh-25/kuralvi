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
import 'package:kuralvi_mobile/features/member/member_assist.dart';
import 'package:kuralvi_mobile/features/member/sakhi_mode_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

Future<void> _enterPin1234(WidgetTester tester) async {
  for (final digit in const ['1', '2', '3', '4']) {
    await tester.tap(find.text(digit).last);
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 6, 9);

  Future<ProviderContainer> open(
    WidgetTester tester, {
    String location = '/sakhi',
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = KuralviDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final c = ProviderContainer(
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
        kuralviRepositoryProvider.overrideWithValue(
          MockKuralviRepository(nowProvider: () => fixedNow),
        ),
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
    return c;
  }

  Future<void> pickHelperAndMember(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('sakhi_helper_mem_lakshmi')));
    await tester.pumpAndSettle();
    await _enterPin1234(tester);
    final meena = find.byKey(const Key('sakhi_member_mem_meena'));
    await tester.ensureVisible(meena);
    await tester.pumpAndSettle();
    await tester.tap(meena);
    await tester.pumpAndSettle();
  }

  testWidgets('Digital Sakhi helps a member: PIN, consent, then member home '
      'with the assisted banner', (tester) async {
    final c = await open(tester);

    // Step 1: only trained Sakhis are listed as helpers.
    expect(find.byKey(const Key('sakhi_helper_mem_lakshmi')), findsOneWidget);
    expect(find.byKey(const Key('sakhi_helper_mem_meena')), findsNothing);

    await tester.tap(find.byKey(const Key('sakhi_helper_mem_lakshmi')));
    await tester.pumpAndSettle();
    await _enterPin1234(tester);

    // Step 2: she can never pick herself.
    expect(find.byKey(const Key('sakhi_member_mem_lakshmi')), findsNothing);
    final meena = find.byKey(const Key('sakhi_member_mem_meena'));
    await tester.ensureVisible(meena);
    await tester.pumpAndSettle();
    await tester.tap(meena);
    await tester.pumpAndSettle();

    // Step 3: the member must agree before anything is recorded.
    expect(find.byKey(const Key('sakhi_consent_question')), findsOneWidget);
    expect(c.read(assistedSessionProvider), isNull);
    await tester.tap(find.byKey(const Key('sakhi_consent_yes')));
    await tester.pumpAndSettle();

    final session = c.read(assistedSessionProvider);
    expect(session, isNotNull);
    expect(session!.helperId, 'mem_lakshmi');
    expect(session.memberId, 'mem_meena');
    expect(session.consentRef, isNotEmpty);
    expect(c.read(activeProfileProvider).id, 'mem_meena');
    expect(find.byType(M03HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('assisted_banner')), findsOneWidget);
    expect(find.text('Lakshmi S is helping Meena K'), findsOneWidget);

    // Ending the session clears it.
    await tester.tap(find.byKey(const Key('assisted_end_btn')));
    await tester.pumpAndSettle();
    expect(c.read(assistedSessionProvider), isNull);
  });

  testWidgets('member saying no starts no session and changes no profile', (
    tester,
  ) async {
    final c = await open(tester);
    await pickHelperAndMember(tester);

    await tester.tap(find.byKey(const Key('sakhi_consent_no')));
    await tester.pumpAndSettle();

    expect(c.read(assistedSessionProvider), isNull);
    expect(c.read(activeProfileProvider).id, 'mem_kavitha');
    expect(find.byType(SakhiModeScreen), findsOneWidget);
    expect(find.byKey(const Key('sakhi_consent_question')), findsNothing);
  });

  testWidgets('profile picker opens Digital Sakhi help', (tester) async {
    await open(tester, location: '/m01');
    final btn = find.byKey(const Key('m01_sakhi_btn'));
    await tester.ensureVisible(btn);
    await tester.pumpAndSettle();
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(find.byType(SakhiModeScreen), findsOneWidget);
  });
}
