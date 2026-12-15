import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';

void main() {
  const statusBar = 35.0;
  const gestureBar = 24.0;

  for (final role in [Role.leader, Role.operator]) {
    testWidgets('bottom bar for $role has no blank strip around its tabs', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(411, 891)
        ..padding = const FakeViewPadding(top: statusBar, bottom: gestureBar)
        ..viewPadding = const FakeViewPadding(
          top: statusBar,
          bottom: gestureBar,
        );
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localeProvider.overrideWith((ref) => const Locale('en')),
            activeProfileProvider.overrideWith(
              (ref) => ActiveProfile(
                id: 'mem_kavitha',
                name: 'Kavitha R',
                role: role,
              ),
            ),
          ],
          child: const KuralviMobileApp(initialLocation: '/l/home'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final bar = tester.getRect(find.byType(BottomAppBar));
      expect(bar.height, 72 + gestureBar);

      final home = find.descendant(
        of: find.byType(BottomAppBar),
        matching: find.text('Home'),
      );
      final pill = tester.getRect(
        find.descendant(
          of: find.ancestor(of: home, matching: find.byType(Column)).first,
          matching: find.byType(AnimatedContainer),
        ),
      );
      final above = pill.top - bar.top;
      final below = bar.bottom - gestureBar - tester.getRect(home).bottom;
      expect((above - below).abs(), lessThanOrEqualTo(1));

      if (role == Role.operator) {
        final speak = find.descendant(
          of: find.byType(BottomAppBar),
          matching: find.text('Speak'),
        );
        expect(
          (tester.getRect(speak).bottom - tester.getRect(home).bottom).abs(),
          lessThanOrEqualTo(2),
        );
      }
    });
  }
}
