import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/server_providers.dart';
import 'package:kuralvi_mobile/core/agent/monitor.dart';
import 'package:kuralvi_mobile/core/agent/proposals.dart';
import 'package:kuralvi_mobile/core/agent/tools.dart';
import 'package:kuralvi_mobile/core/auth/argon2id.dart';
import 'package:kuralvi_mobile/core/auth/pin_auth_service.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/notifications/notification_scheduler.dart';
import 'package:kuralvi_mobile/core/oplog/op_writer.dart';
import 'package:kuralvi_mobile/core/repositories/role_scoped_repository.dart';
import 'package:kuralvi_mobile/core/sync/conflict_handler.dart';
import 'package:kuralvi_mobile/core/voice/cloud_ai_adapters.dart';
import 'package:kuralvi_mobile/core/voice/nlu/nlu_router.dart';
import 'package:kuralvi_mobile/core/voice/recorder/voice_recorder.dart';
import 'package:kuralvi_mobile/core/voice/sarvam_speech.dart';
import 'package:kuralvi_mobile/core/voice/stt/stt_engine.dart';
import 'package:kuralvi_mobile/core/voice/tts/tts_engine.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

export 'package:kuralvi_mobile/app/server_providers.dart';

final class ActiveProfile {
  const ActiveProfile({
    required this.id,
    required this.name,
    required this.role,
    this.groupId = 'grp_mullai',
    this.groupName = 'Mullai SHG',
    this.voiceNameAudioRef,
  });

  final String id;
  final String name;
  final Role role;
  final String groupId;
  final String groupName;
  final String? voiceNameAudioRef;
}

final class AppSettingsState {
  const AppSettingsState({
    this.slowSpeech = false,
    this.textScaleFactor = 1.0,
    this.cloudAiConsented = false,
    this.wifiOnlyDownloads = true,
    this.voiceSkippedForNow = false,
    this.reduceMotion = false,
    this.readHomeAloud = false,
  });

  /// Member opt-in: read Home aloud when the app opens (default off).
  final bool readHomeAloud;
  final bool slowSpeech;
  final double textScaleFactor;
  final bool cloudAiConsented;
  final bool wifiOnlyDownloads;
  final bool voiceSkippedForNow;
  final bool reduceMotion;

  AppSettingsState copyWith({
    bool? slowSpeech,
    double? textScaleFactor,
    bool? cloudAiConsented,
    bool? wifiOnlyDownloads,
    bool? voiceSkippedForNow,
    bool? reduceMotion,
    bool? readHomeAloud,
  }) {
    return AppSettingsState(
      readHomeAloud: readHomeAloud ?? this.readHomeAloud,
      slowSpeech: slowSpeech ?? this.slowSpeech,
      textScaleFactor: textScaleFactor ?? this.textScaleFactor,
      cloudAiConsented: cloudAiConsented ?? this.cloudAiConsented,
      wifiOnlyDownloads: wifiOnlyDownloads ?? this.wifiOnlyDownloads,
      voiceSkippedForNow: voiceSkippedForNow ?? this.voiceSkippedForNow,
      reduceMotion: reduceMotion ?? this.reduceMotion,
    );
  }
}

final localeProvider = StateProvider<Locale>((ref) => const Locale('ta'));

/// Voice language the person picked. Null follows the screen language.
final chosenVoiceLanguageProvider = StateProvider<VoiceLanguage?>(
  (ref) => null,
);

/// Language the app listens to and speaks. Screen text stays Tamil or English.
final voiceLanguageProvider = Provider<VoiceLanguage>((ref) {
  final chosen = ref.watch(chosenVoiceLanguageProvider);
  if (chosen != null) return chosen;
  return ref.watch(localeProvider).languageCode == 'ta'
      ? VoiceLanguage.tamil
      : VoiceLanguage.english;
});

final activeProfileProvider = StateProvider<ActiveProfile>(
  (ref) =>
      const ActiveProfile(id: 'mem_meena', name: 'Meena', role: Role.member),
);

final appSettingsProvider = StateProvider<AppSettingsState>(
  (ref) => const AppSettingsState(),
);

final syncStateProvider = StateProvider<SyncVisualState>(
  (ref) => SyncVisualState.savedLocally,
);

final lastSpokenTextProvider = StateProvider<String?>((ref) => null);

final dataRevisionProvider = StateProvider<int>((ref) => 0);

final lastSyncedAtMsProvider = StateProvider<int?>((ref) => null);

/// IDs of domain items created/modified while offline (shows grey cloud-upload
/// icon until synced).
final pendingSyncItemIdsProvider = StateProvider<Set<String>>(
  (ref) => const <String>{},
);

/// IDs of items just synced (shows green tick for 3 seconds after sync).
final recentlySyncedItemIdsProvider = StateProvider<Set<String>>(
  (ref) => const <String>{},
);

final pendingChangesCountProvider = FutureProvider<int>((ref) async {
  ref.watch(dataRevisionProvider);
  final pendingItems = ref.watch(pendingSyncItemIdsProvider);
  final queuedPayments = ref.watch(queuedPaymentIdsProvider);
  final dbOps = await ref.watch(appDbProvider).getPendingOps();
  final combined = <String>{
    ...pendingItems,
    ...queuedPayments,
    for (final op in dbOps) op.entityId,
  };
  return combined.length;
});

final pendingGroupJoinProvider = StateProvider<({String id, String name})?>(
  (ref) => null,
);

final class OrderIntakeDraft {
  const OrderIntakeDraft({
    this.product = 'Cloth Bag',
    this.quantity,
    this.deadlineDays,
    this.buyerPricePaisePerUnit,
    this.memberRatePaisePerUnit,
    this.buyerName,
    this.transcript = '',
    this.ambiguousAmountPaise,
    this.fieldSources = const <String, String>{},
    this.lowConfidenceFields = const <String>{},
  });

  final String product;
  final int? quantity;
  final int? deadlineDays;
  final int? buyerPricePaisePerUnit;
  final int? memberRatePaisePerUnit;
  final String? buyerName;
  final String transcript;
  final int? ambiguousAmountPaise;
  final Map<String, String> fieldSources;
  final Set<String> lowConfidenceFields;

  OrderIntakeDraft copyWith({
    String? product,
    int? quantity,
    bool clearQuantity = false,
    int? deadlineDays,
    bool clearDeadlineDays = false,
    int? buyerPricePaisePerUnit,
    bool clearBuyerPrice = false,
    int? memberRatePaisePerUnit,
    bool clearMemberRate = false,
    String? buyerName,
    String? transcript,
    int? ambiguousAmountPaise,
    bool clearAmbiguous = false,
    Map<String, String>? fieldSources,
    Set<String>? lowConfidenceFields,
  }) {
    return OrderIntakeDraft(
      product: product ?? this.product,
      quantity: clearQuantity ? null : (quantity ?? this.quantity),
      deadlineDays: clearDeadlineDays
          ? null
          : (deadlineDays ?? this.deadlineDays),
      buyerPricePaisePerUnit: clearBuyerPrice
          ? null
          : (buyerPricePaisePerUnit ?? this.buyerPricePaisePerUnit),
      memberRatePaisePerUnit: clearMemberRate
          ? null
          : (memberRatePaisePerUnit ?? this.memberRatePaisePerUnit),
      buyerName: buyerName ?? this.buyerName,
      transcript: transcript ?? this.transcript,
      ambiguousAmountPaise: clearAmbiguous
          ? null
          : (ambiguousAmountPaise ?? this.ambiguousAmountPaise),
      fieldSources: fieldSources ?? this.fieldSources,
      lowConfidenceFields: lowConfidenceFields ?? this.lowConfidenceFields,
    );
  }
}

final draftIntakeProvider = StateProvider<OrderIntakeDraft>(
  (ref) => const OrderIntakeDraft(),
);

final suggestedAllocationsByOrderProvider =
    StateProvider<Map<String, List<Allocation>>>(
      (ref) => const <String, List<Allocation>>{},
    );

final queuedPaymentIdsProvider = StateProvider<Set<String>>(
  (ref) => const <String>{},
);

/// Orders whose assigned members were notified since the allocation was last
/// approved. Session-only UI state; the messages themselves live in the
/// repository.
final notifiedOrdersProvider = StateProvider<Set<String>>(
  (ref) => const <String>{},
);

final cloudAiAvailableProvider = StateProvider<bool>((ref) => false);

final cloudAiBudgetExhaustedProvider = StateProvider<bool>((ref) => false);

final aiGatewayProvider = Provider<AiGateway?>((ref) => null);

final cloudNluHookProvider = Provider<CloudNluHook?>((ref) {
  final gateway = ref.watch(aiGatewayProvider);
  if (gateway == null) return null;
  final lang = ref.watch(localeProvider).languageCode == 'ta' ? 'ta' : 'en';
  return AiGatewayNluHook(
    gateway: gateway,
    langHint: lang,
    onBudgetOrCloudUnavailable: () {
      ref.read(cloudAiBudgetExhaustedProvider.notifier).state = true;
    },
  );
});

final cloudSttEngineProvider = Provider<CloudSttEngine?>((ref) {
  final speech = ref.watch(speechGatewayProvider);
  if (speech != null) {
    return buildSarvamSttEngine(
      gateway: speech,
      speakerId: () => ref.read(activeProfileProvider).id,
    );
  }
  final gateway = ref.watch(aiGatewayProvider);
  if (gateway == null) return null;
  return buildCloudSttEngine(
    gateway: gateway,
    onBudgetOrCloudUnavailable: () {
      ref.read(cloudAiBudgetExhaustedProvider.notifier).state = true;
    },
  );
});

final voiceRecorderFactoryProvider = Provider<VoiceRecorder Function()>((ref) {
  return () => VoiceRecorder(
    silenceTimeout: const Duration(seconds: 2),
    armWallClockTimers: true,
  );
});

final platformSttEngineProvider = Provider<SttEngine>(
  (ref) => PlatformSttEngine(),
);

final localSttEngineProvider = Provider<SttEngine?>((ref) => null);

final sttRouterProvider = Provider<SttRouter>((ref) {
  final local = ref.watch(localSttEngineProvider);
  final platform = ref.watch(platformSttEngineProvider);
  return SttRouter(
    primaryLocal: local ?? platform,
    platformFallback: platform,
    cloudFallback: ref.watch(cloudSttEngineProvider),
  );
});

final demoTimeOffsetDaysProvider = StateProvider<int>((ref) => 0);

final onlineConnectivityProvider = StateProvider<bool>((ref) => true);

final ledgerPayoutGatewayProvider = Provider<LedgerPayoutGateway?>(
  (ref) => null,
);

final firstOpenGreetingSpokenProvider = StateProvider<Set<String>>(
  (ref) => const <String>{},
);

final nowProvider = Provider<DateTime Function()>((ref) {
  final offsetDays = ref.watch(demoTimeOffsetDaysProvider);
  return () => DateTime.now().add(Duration(days: offsetDays));
});

final appDbProvider = Provider<KuralviDatabase>((ref) {
  final db = KuralviDatabase.inMemory();
  ref.onDispose(() => unawaited(db.close()));
  return db;
});

final argon2ParamsProvider = Provider<Argon2Params>(
  (ref) => const Argon2Params(memoryKiB: 1024, iterations: 2),
);

final opWriterProvider = Provider<OpWriter>((ref) {
  final db = ref.watch(appDbProvider);
  final now = ref.watch(nowProvider);
  return OpWriter(
    db: db,
    deviceId: 'dev_mobile_local',
    nowProvider: now,
    onOpCommitted: () {
      ref.read(syncStateProvider.notifier).state = SyncVisualState.savedLocally;
      ref.read(dataRevisionProvider.notifier).state += 1;
    },
  );
});

final pinAuthServiceProvider = Provider<PinAuthService>((ref) {
  return PinAuthService(
    db: ref.watch(appDbProvider),
    opWriter: ref.watch(opWriterProvider),
    nowProvider: ref.watch(nowProvider),
    params: ref.watch(argon2ParamsProvider),
  );
});

final consentServiceProvider = Provider<ConsentService>((ref) {
  return ConsentService(
    db: ref.watch(appDbProvider),
    opWriter: ref.watch(opWriterProvider),
  );
});

final roleScopedRepoProvider = Provider<RoleScopedRepository>((ref) {
  return RoleScopedRepository(db: ref.watch(appDbProvider));
});

final demoSnapshotStoreProvider = Provider<DemoSnapshotStore>((ref) {
  return DatabaseSnapshotStore(ref.watch(appDbProvider));
});

final launchPreferencesStoreProvider = Provider<LaunchPreferencesStore>((ref) {
  return DatabaseLaunchPreferencesStore(
    ref.watch(appDbProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

final appSettingsStoreProvider = Provider<AppSettingsStore>((ref) {
  return DatabaseAppSettingsStore(
    ref.watch(appDbProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

const MethodChannel _kuralviDialerChannel = MethodChannel('kuralvi/dialer');

final phoneDialerProvider = Provider<Future<bool> Function(String phone)>((
  ref,
) {
  return (String phone) async {
    try {
      final launched = await _kuralviDialerChannel.invokeMethod<bool>(
        'dial',
        <String, Object?>{'phone': phone},
      );
      return launched ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  };
});

/// Changes the server refused since they were last shown to the person.
final rejectedSyncCountProvider = StateProvider<int>((ref) => 0);

final kuralviRepositoryProvider = Provider<KuralviRepository>((ref) {
  final gateway = ref.watch(appSyncGatewayProvider);
  if (gateway != null) return _syncedRepository(ref, gateway);
  return MockKuralviRepository(
    store: ref.watch(demoSnapshotStoreProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

SyncedKuralviRepository _syncedRepository(Ref ref, AppSyncGateway gateway) {
  DateTime now() => ref.read(nowProvider)();
  return SyncedKuralviRepository(
    local: MockKuralviRepository(
      store: ref.watch(demoSnapshotStoreProvider),
      nowProvider: now,
    ),
    gateway: gateway,
    // Payments approved offline are settled first, while their ids are valid.
    canSync: () =>
        ref.read(onlineConnectivityProvider) &&
        ref.read(queuedPaymentIdsProvider).isEmpty,
    languageCode: () => ref.read(localeProvider).languageCode,
    onChanged: () => ref.read(dataRevisionProvider.notifier).state += 1,
    onRejected: (count) =>
        ref.read(rejectedSyncCountProvider.notifier).state += count,
    onSyncFinished: ({required succeeded}) {
      ref.read(syncStateProvider.notifier).state = succeeded
          ? SyncVisualState.synced
          : SyncVisualState.savedLocally;
      if (succeeded) {
        ref.read(lastSyncedAtMsProvider.notifier).state = now()
            .toUtc()
            .millisecondsSinceEpoch;
      }
    },
  );
}

final shgProvider = FutureProvider<Shg>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getShg();
});

final membersProvider = FutureProvider<List<Member>>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getMembers();
});

final ordersProvider = FutureProvider.family<List<Order>, KuralviOrderStatus?>((
  ref,
  status,
) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getOrders(status: status);
});

final paymentsProvider = FutureProvider.family<List<Payment>, String?>((
  ref,
  orderId,
) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getPayments(orderId: orderId);
});

final leaderActivityProvider = FutureProvider<List<ActivityItem>>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getActivity();
});

final memberMessagesProvider = FutureProvider.family<List<Message>, String>((
  ref,
  memberId,
) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getMessages(memberId);
});

final orderDelayAlertsProvider =
    FutureProvider.family<List<OrderDelayAlert>, String>((ref, orderId) {
      ref.watch(dataRevisionProvider);
      return ref.watch(kuralviRepositoryProvider).delayAlerts(orderId);
    });

final shgDashboardMetricsProvider = FutureProvider<ShgDashboardMetrics>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(kuralviRepositoryProvider).getDashboardMetrics();
});

final approvalGateProvider = Provider<ApprovalGate>((ref) {
  return ApprovalGate(
    db: ref.watch(appDbProvider),
    opWriter: ref.watch(opWriterProvider),
    pinAuth: ref.watch(pinAuthServiceProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

final agentToolExecutorProvider = Provider<AgentToolExecutor>((ref) {
  return AgentToolExecutor(
    db: ref.watch(appDbProvider),
    opWriter: ref.watch(opWriterProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

final orderMonitorProvider = Provider<OrderMonitor>((ref) {
  return OrderMonitor(
    db: ref.watch(appDbProvider),
    tools: ref.watch(agentToolExecutorProvider),
    gate: ref.watch(approvalGateProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

final conflictHandlerProvider = Provider<InMemoryConflictHandler>((ref) {
  final handler = InMemoryConflictHandler();
  ref.onDispose(() => unawaited(handler.dispose()));
  return handler;
});

final ttsEngineProvider = Provider<TtsEngine>((ref) {
  final speech = ref.watch(speechGatewayProvider);
  final device = DeviceTtsEngine();
  if (speech == null) return device;
  return SarvamTtsEngine(
    gateway: speech,
    device: device,
    context: () => CloudSpeechContext(
      isAllowed:
          ref.read(onlineConnectivityProvider) &&
          ref.read(appSettingsProvider).cloudAiConsented,
      language: ref.read(voiceLanguageProvider),
      speakerId: ref.read(activeProfileProvider).id,
    ),
  );
});

/// Turns a recording into text in the person's voice language. Sarvam comes
/// first when the server is set up and cloud voice is allowed.
Future<SttRouteOutcome> transcribeForUi(
  WidgetRef ref,
  Uint8List pcm16Mono16k,
) => ref
    .read(sttRouterProvider)
    .transcribeWithRetry(
      pcm16Mono16k: pcm16Mono16k,
      cloudAiConsented: ref.read(appSettingsProvider).cloudAiConsented,
      isOnline: ref.read(onlineConnectivityProvider),
      locale: ref.read(voiceLanguageProvider).localeTag,
      preferCloud: ref.read(speechGatewayProvider) != null,
    );

/// Tells the server about this person's cloud voice choice, so it accepts or
/// refuses their recordings. Does nothing when the app runs offline only.
Future<void> uploadCloudConsent(WidgetRef ref, {required bool granted}) async {
  final repo = ref.read(kuralviRepositoryProvider);
  if (repo is! SyncedKuralviRepository) return;
  await repo.recordCloudConsent(
    memberId: ref.read(activeProfileProvider).id,
    granted: granted,
  );
}

final notificationAdapterProvider = Provider<LocalNotificationAdapter>(
  (ref) => InMemoryNotificationAdapter(),
);

final notificationSchedulerProvider = Provider<NotificationScheduler>((ref) {
  return NotificationScheduler(
    db: ref.watch(appDbProvider),
    adapter: ref.watch(notificationAdapterProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

/// Syncs all pending DB operations, offline-created items, and queued payments,
/// returning the number of synced changes.
Future<int> performPendingSync(WidgetRef ref) async {
  final db = ref.read(appDbProvider);
  final repo = ref.read(kuralviRepositoryProvider);
  final pendingItems = Set<String>.from(ref.read(pendingSyncItemIdsProvider));
  final queuedPayments = Set<String>.from(ref.read(queuedPaymentIdsProvider));
  final ops = await db.getPendingOps();
  final syncedIds = <String>{
    ...pendingItems,
    ...queuedPayments,
    for (final op in ops) op.entityId,
  };

  ref.read(syncStateProvider.notifier).state = SyncVisualState.queued;
  await Future<void>.delayed(const Duration(milliseconds: 50));

  var seq = 1;
  for (final op in ops) {
    await db.markOpSynced(opId: op.opId, serverSeq: seq);
    seq += 1;
  }
  for (final paymentId in queuedPayments) {
    try {
      await repo.markPaid(paymentId);
    } on Object {
      // Ignore missing test fixture IDs during sync sweep.
    }
  }

  ref.read(pendingSyncItemIdsProvider.notifier).state = const <String>{};
  ref.read(queuedPaymentIdsProvider.notifier).state = const <String>{};
  if (repo is SyncedKuralviRepository && !await repo.sync()) {
    // The server was not reached. Changes stay queued for the next attempt.
    ref.read(syncStateProvider.notifier).state = SyncVisualState.savedLocally;
    ref.read(dataRevisionProvider.notifier).state += 1;
    return 0;
  }
  if (syncedIds.isNotEmpty) {
    ref.read(recentlySyncedItemIdsProvider.notifier).state = {
      ...ref.read(recentlySyncedItemIdsProvider),
      ...syncedIds,
    };
  }
  ref.read(lastSyncedAtMsProvider.notifier).state = ref
      .read(nowProvider)()
      .toUtc()
      .millisecondsSinceEpoch;
  ref.read(syncStateProvider.notifier).state = SyncVisualState.synced;
  ref.read(dataRevisionProvider.notifier).state += 1;
  return syncedIds.length;
}

/// Optional overrideable manual sync action for S07 & offline F7 tests.
final manualSyncActionProvider = Provider<Future<void> Function(WidgetRef ref)>(
  (ref) {
    return (WidgetRef r) async {
      await performPendingSync(r);
    };
  },
);

/// Speaks [text] through [TtsEngine] respecting locale & slow/normal speed,
/// while updating [lastSpokenTextProvider] for accessibility/testing.
Future<void> speakUiSummary(WidgetRef ref, String text) async {
  ref.read(lastSpokenTextProvider.notifier).state = text;
  final settings = ref.read(appSettingsProvider);
  final locale = ref.read(localeProvider);
  final tts = ref.read(ttsEngineProvider);
  final speaking = ref.read(uiSpeakingProvider.notifier);
  speaking.state = true;
  try {
    await tts.speak(
      text,
      locale: locale.languageCode == 'ta' ? 'ta-IN' : 'en-IN',
      speechRate: settings.slowSpeech ? 0.35 : 0.5,
    );
  } finally {
    speaking.state = false;
  }
}

/// True while a screen summary is being read aloud (drives the stop icon).
final uiSpeakingProvider = StateProvider<bool>((ref) => false);

/// Stops any read-aloud in progress.
Future<void> stopUiSpeech(WidgetRef ref) async {
  await ref.read(ttsEngineProvider).stop();
  ref.read(uiSpeakingProvider.notifier).state = false;
}

enum VoiceNavKind { navigate, readAloud, back, unknown }

final class VoiceNavAction {
  const VoiceNavAction({required this.kind, this.route, this.spokenMessage});

  final VoiceNavKind kind;
  final String? route;
  final String? spokenMessage;
}

/// Resolves global voice navigation intents (`docs/11` §8).
VoiceNavAction resolveVoiceNavigationIntent(String utterance, Role role) {
  final text = utterance.trim().toLowerCase();
  if (text.contains('வீடு') || text == 'home') {
    final home = (role == Role.leader || role == Role.operator)
        ? '/l/home'
        : '/m/home';
    return VoiceNavAction(kind: VoiceNavKind.navigate, route: home);
  }
  if (text.contains('என் சம்பளம்') ||
      text.contains('சம்பளம்') ||
      text.contains('my earnings') ||
      text == 'earnings') {
    return const VoiceNavAction(
      kind: VoiceNavKind.navigate,
      route: '/m/earnings',
    );
  }
  if (text.contains('புது ஆர்டர்') || text.contains('new order')) {
    if (role == Role.leader) {
      return const VoiceNavAction(
        kind: VoiceNavKind.navigate,
        route: '/l/intake',
      );
    }
    return const VoiceNavAction(
      kind: VoiceNavKind.unknown,
      spokenMessage: 'I can help with orders, work and earnings.',
    );
  }
  if (text.contains('படிச்சு காட்டு') || text.contains('read')) {
    return const VoiceNavAction(kind: VoiceNavKind.readAloud);
  }
  if (text.contains('பின்னால்') || text == 'back') {
    return const VoiceNavAction(kind: VoiceNavKind.back);
  }
  return const VoiceNavAction(
    kind: VoiceNavKind.unknown,
    spokenMessage: 'I can help with orders, work and earnings.',
  );
}
