import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_mobile/widgets/voice_language_picker.dart';

void main() {
  testWidgets('lists six languages, saves the choice, asks for online voice', (
    tester,
  ) async {
    final store = InMemoryAppSettingsStore();
    final container = ProviderContainer(
      overrides: [appSettingsStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VoiceLanguagePicker())),
      ),
    );

    for (final name in [
      'தமிழ்',
      'हिन्दी',
      'English',
      'മലയാളം',
      'ಕನ್ನಡ',
      'తెలుగు',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(container.read(voiceLanguageProvider), VoiceLanguage.tamil);
    expect(find.byKey(const Key('voice_language_needs_cloud')), findsNothing);

    await tester.tap(find.byKey(const Key('voice_language_kn')));
    await tester.pump();
    expect(container.read(voiceLanguageProvider), VoiceLanguage.kannada);
    expect((await store.load())!.voiceLanguageCode, 'kn');
    expect(find.byKey(const Key('voice_language_needs_cloud')), findsOneWidget);
  });

  test('the voice follows the screen language until one is picked', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(localeProvider.notifier).state = const Locale('en');
    expect(container.read(voiceLanguageProvider), VoiceLanguage.english);
  });
}
