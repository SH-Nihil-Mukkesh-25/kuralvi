import 'dart:async';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/voice/recorder/voice_recorder.dart';
import 'package:kuralvi_mobile/core/voice/stt/stt_engine.dart';
import 'package:kuralvi_mobile/data/repositories/mock_kuralvi_repository.dart';
import 'package:kuralvi_mobile/features/member/m10_messages_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

final class _FakePcmSource implements PcmAudioSource {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<Stream<Uint8List>> startStream({
    required int sampleRate,
    required int channels,
  }) async => _controller.stream;

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

final class _FakeSttEngine implements SttEngine {
  @override
  String get name => 'fake_local_stt';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<SttResult> transcribe(
    Uint8List pcm16Mono16k, {
    String locale = 'ta-IN',
  }) async => const SttResult(
    transcript: 'Thank you, noted.',
    confidence: 0.95,
    engineName: 'fake_local_stt',
  );

  @override
  Future<void> unload() async {}
}

ProviderContainer _makeContainer({
  required DateTime fixedNow,
  required KuralviDatabase db,
  required MockKuralviRepository repo,
  bool online = true,
}) {
  return ProviderContainer(
    overrides: [
      activeProfileProvider.overrideWith(
        (ref) => const ActiveProfile(
          id: 'mem_meena',
          name: 'Meena K',
          role: Role.member,
        ),
      ),
      localeProvider.overrideWith((ref) => const Locale('en')),
      nowProvider.overrideWithValue(() => fixedNow),
      kuralviRepositoryProvider.overrideWithValue(repo),
      appDbProvider.overrideWithValue(db),
      onlineConnectivityProvider.overrideWith((ref) => online),
      localSttEngineProvider.overrideWithValue(_FakeSttEngine()),
      voiceRecorderFactoryProvider.overrideWithValue(
        () => VoiceRecorder(
          source: _FakePcmSource(),
          silenceTimeout: const Duration(milliseconds: 50),
          armWallClockTimers: true,
        ),
      ),
    ],
  );
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 6, 9);

  testWidgets('Member Home has no nav bar or drawer; avatar opens Me', (
    tester,
  ) async {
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
          child: KuralviMobileApp(initialLocation: '/m/home'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BottomAppBar), findsNothing);
    expect(find.byType(VoiceOrb), findsNothing);
    expect(find.byType(Drawer), findsNothing);
    await tester.tap(find.byKey(const Key('m03_avatar')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('m12_logout')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('m12_logout')), findsOneWidget);
  });

  testWidgets(
    'Messages lists seed messages, opens 20sp detail screen with Listen & '
    'Reply by voice, and updates Home unread count',
    (tester) async {
      final db = KuralviDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = MockKuralviRepository(nowProvider: () => fixedNow);
      final container = _makeContainer(
        fixedNow: fixedNow,
        db: db,
        repo: repo,
        online: false,
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MediaQuery(
            data: MediaQueryData(size: Size(390, 844)),
            child: KuralviMobileApp(initialLocation: '/m/messages'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('₹4,200 sent to your UPI.'), findsOneWidget);
      expect(
        find.text('New order: Jute bags. Your share is 120 bags.'),
        findsOneWidget,
      );
      expect(
        find.text('Group meeting Friday 4 pm at the community hall.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('m10_unread_dot_msg_meena_paid')),
        findsOneWidget,
      );

      // Tap message -> marks read, opens M10MessageDetailScreen at 20sp
      await tester.tap(find.byKey(const Key('m10_msg_msg_meena_paid')));
      await tester.pumpAndSettle();

      expect(find.byType(M10MessageDetailScreen), findsOneWidget);
      final bodyText = tester.widget<Text>(
        find.byKey(const Key('m10_detail_body_msg_meena_paid')),
      );
      expect(bodyText.style?.fontSize, 20);

      // Listen button speaks rupees in words
      await tester.tap(find.byKey(const Key('m10_detail_listen_btn')));
      await tester.pump();
      expect(
        container.read(lastSpokenTextProvider),
        'four thousand two hundred rupees sent to your UPI.',
      );

      // Reply by voice -> calm confirmation -> Done -> Home
      await tester.tap(find.byKey(const Key('m10_reply_voice_btn')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      final afterReply = await repo.getMessages('mem_meena');
      expect(afterReply.any((m) => m.senderName == 'Meena K'), isTrue);
      expect(find.byKey(const Key('m10_reply_done')), findsOneWidget);

      await tester.tap(find.byKey(const Key('m10_reply_done_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Messages (1 new)'), findsOneWidget);
    },
  );
}
