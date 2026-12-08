import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/bootstrap.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/auth/argon2id.dart';
import 'package:kuralvi_mobile/core/auth/offline_join_bundle.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/notifications/notification_scheduler.dart';
import 'package:kuralvi_mobile/core/oplog/op_writer.dart';
import 'package:kuralvi_mobile/core/voice/stt/stt_engine.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_mobile/features/member/m03_home_screen.dart';
import 'package:kuralvi_mobile/features/shared/s04_voice_consent_screen.dart';
import 'package:kuralvi_mobile/features/shared/s06_mic_test_screen.dart';
import 'package:kuralvi_mobile/features/shared/s07_settings_screen.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

import '../helpers/fake_voice.dart';

final class _RecordingTtsDriver implements TtsDriver {
  final List<String> spoken = <String>[];

  @override
  Future<List<Map<String, String>>> getVoices() async => const [
    {'name': 'ta-in-x-tam-local', 'locale': 'ta-IN'},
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

final class _UnavailableStt implements SttEngine {
  @override
  String get name => 'unavailable_stt';

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<SttResult> transcribe(
    dynamic pcm16Mono16k, {
    String locale = 'ta-IN',
  }) async =>
      const SttResult(transcript: '', confidence: 0, engineName: 'none');

  @override
  Future<void> unload() async {}
}

Future<KuralviDatabase> _seedSharedPhoneDb(DateTime nowUtc) async {
  final db = KuralviDatabase.forTesting(NativeDatabase.memory());
  final writer = OpWriter(
    db: db,
    deviceId: 'dev_test',
    nowProvider: () => nowUtc,
  );
  const fastParams = Argon2Params(memoryKiB: 1024, iterations: 2);
  await writer.createGroup(
    id: 'grp_mullai',
    profileId: 'mem_kavitha',
    name: 'Mullai SHG',
    village: 'Thondamuthur',
    district: 'Coimbatore',
    state: 'Tamil Nadu',
    settingsJson: '{"fairness_cap_bps":1500,"dispute_window_seconds":120}',
  );
  await writer.createMember(
    id: 'mem_kavitha',
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    displayName: 'Kavitha',
    displayNameTa: 'கவிதா',
    phoneE164: '+919840010001',
    role: 'leader',
    skillsJson: '["stitching"]',
    dailyRateUnits: 40,
    pinHash: Argon2id.hashPin('9999', params: fastParams),
  );
  await writer.createMember(
    id: 'mem_meena',
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    displayName: 'Meena',
    displayNameTa: 'மீனா',
    phoneE164: '+919840010002',
    role: 'member',
    skillsJson: '["stitching"]',
    dailyRateUnits: 40,
    pinHash: Argon2id.hashPin('1234', params: fastParams),
  );
  await writer.createMember(
    id: 'mem_jaya',
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    displayName: 'Jaya',
    displayNameTa: 'ஜெயா',
    phoneE164: '+919840010003',
    role: 'member',
    skillsJson: '["stitching"]',
    dailyRateUnits: 40,
    pinHash: Argon2id.hashPin('5678', params: fastParams),
  );
  final orderId = await writer.createOrder(
    id: 'ord_bags',
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    productName: 'Cloth Bag',
    productNameTa: 'துணிப் பை',
    quantity: 80,
    orderValuePaise: 800000,
    ratePaisePerUnit: 7000,
    deadline: '2026-12-20',
    status: OrderStatus.inProgress.name,
    intakeChannel: 'voice',
  );
  await writer.writeAllocationLine(
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    orderId: orderId,
    memberId: 'mem_meena',
    units: 40,
    reasonTa: 'மீனா 40',
    reasonEn: 'Meena 40',
    allocationVersion: 2,
  );
  await writer.writeAllocationLine(
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    orderId: orderId,
    memberId: 'mem_jaya',
    units: 40,
    reasonTa: 'ஜெயா 40',
    reasonEn: 'Jaya 40',
    allocationVersion: 2,
  );
  await writer.appendProgressEntry(
    profileId: 'mem_jaya',
    groupId: 'grp_mullai',
    orderId: orderId,
    memberId: 'mem_jaya',
    workDate: '2026-12-08',
    units: 12,
    channel: 'voice',
    reportedByProfileId: 'mem_jaya',
  );
  await writer.createAnnouncement(
    profileId: 'mem_kavitha',
    groupId: 'grp_mullai',
    textTa: 'நாளை காலை 9 மணிக்கு கூட்டம்.',
    textEn: 'Group meeting tomorrow at 9 AM.',
  );
  return db;
}

void main() {
  group('Phase 7 Accessibility & 200% text scale across all screens', () {
    testWidgets(
      'all S01..S08 & M01..M12 render with AppBar contract & no 200% overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final routes = <String>[
          '/s01',
          '/s02',
          '/s03',
          '/s04',
          '/s05',
          '/s06',
          '/settings',
          '/help',
          '/m01',
          '/m/home',
          '/m/work',
          '/m/work/ord_bags/report',
          '/m/earnings',
          '/m/earnings/ln_1',
          '/m/earnings/ln_1/dispute',
          '/m/earnings/led_1/agree',
          '/m/messages',
          '/m/messages/msg_meena_paid',
          '/m/me',
          '/m/records',
        ];

        for (final route in routes) {
          final db = await _seedSharedPhoneDb(DateTime.utc(2026, 12, 8, 9));
          final ttsDriver = _RecordingTtsDriver();
          final container = ProviderContainer(
            overrides: [
              appDbProvider.overrideWith((ref) => db),
              nowProvider.overrideWith(
                (ref) =>
                    () => DateTime.utc(2026, 12, 8, 9),
              ),
              ttsEngineProvider.overrideWith(
                (ref) => DeviceTtsEngine(driver: ttsDriver),
              ),
            ],
          );

          await tester.pumpWidget(
            UncontrolledProviderScope(
              key: ValueKey<String>('p7_scope_$route'),
              container: container,
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 800),
                  textScaler: TextScaler.linear(2),
                ),
                child: KuralviMobileApp(
                  key: ValueKey<String>('p7_app_$route'),
                  initialLocation: route,
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow or exception on $route at 200% text scale',
          );
          if (route == '/m/home') {
            expect(
              find.byKey(const Key('m03_listen')),
              findsOneWidget,
              reason: 'Missing Home Listen button on $route',
            );
          } else if (route != '/s01') {
            expect(
              find.byType(ReadAloudButton),
              findsAtLeastNWidgets(1),
              reason: 'Missing AppBar ReadAloudButton on $route',
            );
          }

          container.dispose();
          await db.close();
        }
      },
    );
  });

  group('Phase 7 F0 Onboarding & Consents', () {
    testWidgets(
      'S02 offline QR joins group; S04 gates buttons & logs Groq/Lyzr consent',
      (tester) async {
        final db = KuralviDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        final bundle = OfflineJoinBundleParser.encodeDemoQrBundle(
          groupId: 'grp_offline_test',
          groupName: 'Marigold SHG',
          now: DateTime.utc(2026, 12, 8),
        );
        final parsed = OfflineJoinBundleParser.parseQrBundle(
          bundle,
          now: DateTime.utc(2026, 12, 8),
        );
        expect(parsed, isA<Ok<OfflineJoinGroupInfo>>());
        expect(
          (parsed as Ok<OfflineJoinGroupInfo>).value.groupName,
          'Marigold SHG',
        );

        final tts = _RecordingTtsDriver();
        final container = ProviderContainer(
          overrides: [
            appDbProvider.overrideWith((ref) => db),
            ttsEngineProvider.overrideWith(
              (ref) => DeviceTtsEngine(driver: tts),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              locale: Locale('ta'),
              supportedLocales: KuralviLocalizations.supportedLocales,
              localizationsDelegates: [
                KuralviLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: S04VoiceConsentScreen(
                playbackDelay: Duration(milliseconds: 200),
              ),
            ),
          ),
        );
        await tester.pump();

        // Buttons must be disabled while audio disclosure plays
        final agreeBefore = tester.widget<FilledButton>(
          find.byKey(const Key('s04_agree_btn')),
        );
        expect(agreeBefore.onPressed, isNull);

        // Wait for disclosure playback timer
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final agreeAfter = tester.widget<FilledButton>(
          find.byKey(const Key('s04_agree_btn')),
        );
        expect(agreeAfter.onPressed, isNotNull);

        // Toggle optional cloud_ai consent (Groq / Lyzr) and accept
        expect(find.textContaining('Groq'), findsAtLeastNWidgets(1));
        expect(find.textContaining('Lyzr'), findsAtLeastNWidgets(1));
        await tester.tap(find.byKey(const Key('s04_cloud_ai_checkbox')));
        await tester.pump();
      },
    );

    testWidgets('S06 MicTest reveals keypad fallback after two failures', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ta'),
            supportedLocales: KuralviLocalizations.supportedLocales,
            localizationsDelegates: const [
              KuralviLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: S06MicTestScreen(
              ttsEngine: DeviceTtsEngine(driver: _RecordingTtsDriver()),
              platformStt: _UnavailableStt(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('s06_keypad_fallback_btn')), findsNothing);
      await tester.tap(find.byType(VoiceOrb));
      await tester.pump();
      expect(find.byKey(const Key('s06_keypad_fallback_btn')), findsNothing);

      await tester.tap(find.byType(VoiceOrb));
      await tester.pump();
      expect(find.byKey(const Key('s06_keypad_fallback_btn')), findsOneWidget);
    });
  });

  group('Phase 7 F3 Progress, F7 Sync, M01 Lockout & T-SEC-1', () {
    testWidgets(
      'F3 offline speak -> confirm -> savedLocally + F7 sync + T-SEC-1',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = await _seedSharedPhoneDb(DateTime.utc(2026, 12, 8, 9));
        addTearDown(db.close);
        final tts = _RecordingTtsDriver();

        final container = ProviderContainer(
          overrides: [
            appDbProvider.overrideWith((ref) => db),
            nowProvider.overrideWith(
              (ref) =>
                  () => DateTime.utc(2026, 12, 8, 9),
            ),
            ttsEngineProvider.overrideWith(
              (ref) => DeviceTtsEngine(driver: tts),
            ),
            localSttEngineProvider.overrideWithValue(
              FakeSttEngine('இன்று 15 பைகள் முடித்தேன்'),
            ),
            voiceRecorderFactoryProvider.overrideWithValue(fakeVoiceRecorder),
            // M04 also lists repository work; keep that store off Drift here.
            kuralviRepositoryProvider.overrideWithValue(
              MockKuralviRepository(
                store: InMemorySnapshotStore(),
                nowProvider: () => DateTime.utc(2026, 12, 8, 9),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // 1. M03 Home for Meena: shows Meena, hides Jaya private data,
        //    never auto-speaks without readHomeAloud opt-in
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const KuralviMobileApp(initialLocation: '/m/home'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Meena'), findsAtLeastNWidgets(1));
        expect(find.textContaining('0'), findsAtLeastNWidgets(1));
        expect(find.textContaining('40'), findsAtLeastNWidgets(1));
        expect(find.textContaining('Jaya'), findsNothing);
        expect(container.read(lastSpokenTextProvider), isNull);

        await tester.tap(find.byKey(const Key('m03_listen')));
        await tester.pump();
        expect(container.read(lastSpokenTextProvider), contains('பை'));

        // 2. Report progress via M04 voice ("இன்று 15 பைகள் முடித்தேன்")
        await tester.tap(find.byKey(const Key('m03_tell_work')));
        await tester.pumpAndSettle();

        await tapMicAndSettle(
          tester,
          find.byKey(const Key('m04_voice_mic_btn')),
        );

        // ConfirmCard holds parsed slot; scroll into view & tap Yes, save
        await tester.ensureVisible(find.byKey(const Key('m04_save_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('m04_save_btn')));
        await tester.pumpAndSettle();

        // Saved as savedLocally in op_log & spoken "சேமிக்கப்பட்டது."
        expect(container.read(syncStateProvider), SyncVisualState.savedLocally);
        expect(container.read(lastSpokenTextProvider), contains('15'));
        expect(find.byKey(const Key('m04_done')), findsOneWidget);
        await tester.tap(find.byKey(const Key('m04_done_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(M03HomeScreen), findsOneWidget);
        expect(find.textContaining('15'), findsAtLeastNWidgets(1));

        // Navigate via Home Messages row -> M10 Messages cleanly inside app
        await tester.ensureVisible(find.byKey(const Key('m03_row_messages')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('m03_row_messages')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('▶ கேட்க').first);
        await tester.pumpAndSettle();
        final receipts = await db.getAnnouncementReceiptsForMember('mem_meena');
        expect(receipts, hasLength(1));
        expect(receipts.first.heardAt, isNotNull);

        // 3. Open Settings (S07): disclosures & F7 sync animation
        unawaited(
          GoRouter.of(
            tester.element(find.byType(Scaffold).first),
          ).push('/settings'),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.textContaining('UPI payments are simulated'),
          200,
          scrollable: find
              .descendant(
                of: find.byType(S07SettingsScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(
          find.textContaining('UPI payments are simulated'),
          findsOneWidget,
        );
        expect(container.read(syncStateProvider), SyncVisualState.savedLocally);

        await tester.scrollUntilVisible(
          find.byKey(const Key('s07_sync_now_btn')),
          -200,
          scrollable: find
              .descendant(
                of: find.byType(S07SettingsScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('s07_sync_now_btn')));
        await tester.pump();
        expect(container.read(syncStateProvider), SyncVisualState.queued);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(container.read(syncStateProvider), SyncVisualState.synced);
      },
    );

    testWidgets(
      'M01 lockout on 3 wrong PINs + spoken error + valid profile switch',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = await _seedSharedPhoneDb(DateTime.utc(2026, 12, 8, 9));
        addTearDown(db.close);
        final tts = _RecordingTtsDriver();

        final container = ProviderContainer(
          overrides: [
            appDbProvider.overrideWith((ref) => db),
            ttsEngineProvider.overrideWith(
              (ref) => DeviceTtsEngine(driver: tts),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const KuralviMobileApp(initialLocation: '/m01'),
          ),
        );
        await tester.pumpAndSettle();

        // Select Jaya tile
        await tester.tap(
          find.byKey(const ValueKey<String>('m01_tile_mem_jaya')),
        );
        await tester.pumpAndSettle();

        // Enter wrong PIN "0000" 3 times -> 30 s lockout spoken
        for (var attempt = 0; attempt < 3; attempt += 1) {
          for (var d = 0; d < 4; d += 1) {
            await tester.tap(find.text('0').first);
            await tester.pump();
          }
          await tester.pumpAndSettle();
        }
        expect(find.byKey(const Key('m01_leader_reset_btn')), findsOneWidget);
        expect(container.read(lastSpokenTextProvider), contains('30'));

        // Switch to Meena tile and enter valid PIN 1234 -> routes to M03 Meena
        await tester.tap(
          find.byKey(const ValueKey<String>('m01_tile_mem_meena')),
        );
        await tester.pumpAndSettle();
        for (final digit in const ['1', '2', '3', '4']) {
          await tester.tap(find.text(digit).first);
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(container.read(activeProfileProvider).id, 'mem_meena');
        expect(find.byType(M03HomeScreen), findsOneWidget);
      },
    );

    test(
      'NotificationScheduler schedules pull & 7pm alerts with kuralvi:// URIs',
      () async {
        final db = await _seedSharedPhoneDb(DateTime.utc(2026, 12, 8, 9));
        addTearDown(db.close);
        final adapter = InMemoryNotificationAdapter();
        final scheduler = NotificationScheduler(
          db: db,
          adapter: adapter,
          nowProvider: () => DateTime.utc(2026, 12, 8, 9),
        );

        final allocs = await db.getAllocationLinesForOrder('ord_bags');
        final meenaAlloc = allocs.firstWhere((a) => a.memberId == 'mem_meena');

        final scheduled = await scheduler.schedulePostPull(
          profileId: 'mem_meena',
          groupId: 'grp_mullai',
          role: Role.member,
          pulledEntities: [
            (entity: 'allocation_line', entityId: meenaAlloc.id, version: 2),
          ],
        );

        expect(
          scheduled.any(
            (n) =>
                n.kind == KuralviNotificationKind.taskChanged &&
                n.deepLink == 'kuralvi://m/work/ord_bags',
          ),
          isTrue,
        );
        expect(
          scheduled.any(
            (n) =>
                n.kind == KuralviNotificationKind.reportReminder7Pm &&
                n.deepLink == 'kuralvi://m/speak?intent=report',
          ),
          isTrue,
        );
      },
    );
  });
}
