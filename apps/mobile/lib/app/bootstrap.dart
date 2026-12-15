import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/router.dart';
import 'package:kuralvi_mobile/core/demo/demo_db_seed.dart';
import 'package:kuralvi_mobile/core/demo/demo_scenario_generator.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// How often an open app looks for changes made on the website.
const Duration _syncInterval = Duration(seconds: 10);

class KuralviMobileApp extends ConsumerStatefulWidget {
  const KuralviMobileApp({this.initialLocation = '/s01', super.key});

  final String initialLocation;

  @override
  ConsumerState<KuralviMobileApp> createState() => _KuralviMobileAppState();
}

class _KuralviMobileAppState extends ConsumerState<KuralviMobileApp>
    with WidgetsBindingObserver {
  late final GoRouter _router;
  Timer? _recentSyncTimer;
  Timer? _topToastTimer;
  Timer? _syncTimer;
  bool _syncPaused = false;
  String? _topToastText;
  bool _topToastIsProblem = false;

  @override
  void initState() {
    super.initState();
    _router = createKuralviRouter(ref, initialLocation: widget.initialLocation);
    WidgetsBinding.instance.addObserver(this);
    final repo = ref.read(kuralviRepositoryProvider);
    final prefsStore = ref.read(launchPreferencesStoreProvider);
    final settingsStore = ref.read(appSettingsStoreProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(repo.getShg().then<void>((_) {}, onError: (_) {}));
      unawaited(_restoreAppSettings(settingsStore));
      if (repo is SyncedKuralviRepository) _startSync();
      if (kDemoSeedWorldJson.isNotEmpty) {
        unawaited(_seedDemoDb());
      }
      if (widget.initialLocation == '/s01') {
        unawaited(_restoreLaunchChoice(prefsStore));
      }
    });
  }

  void _startSync() {
    _syncNow();
    _syncTimer = Timer.periodic(_syncInterval, (_) => _syncNow());
  }

  void _syncNow() {
    final repo = ref.read(kuralviRepositoryProvider);
    if (repo is SyncedKuralviRepository) unawaited(repo.sync());
  }

  /// No polling in the background; catch up as soon as the app is open again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _syncPaused) {
      _syncPaused = false;
      _startSync();
    } else if (state == AppLifecycleState.paused && _syncTimer != null) {
      _syncTimer!.cancel();
      _syncTimer = null;
      _syncPaused = true;
    }
  }

  /// Demo-video only (`KURALVI_DEMO_SEED_JSON`, off by default): seeds the
  /// local Drift DB from the `demo_world.json` contents with the existing
  /// demo scenario generator.
  Future<void> _seedDemoDb() async {
    final db = ref.read(appDbProvider);
    final generator = DemoScenarioGenerator(
      db: db,
      opWriter: ref.read(opWriterProvider),
    );
    final outcome = await seedDemoDbIfRequested(
      worldJson: kDemoSeedWorldJson,
      hasOrders: () async =>
          (await (db.select(db.orders)..limit(1)).get()).isNotEmpty,
      seed: (json) async {
        await db.clearAllTablesForDemo();
        final summary = await generator.seedFromJsonString(json);
        await backdateDemoOrderStart(db, summary.orderId);
      },
      onError: (error, stack) =>
          debugPrint('Demo DB seed error: $error\n$stack'),
    );
    debugPrint('Demo DB seed: ${outcome.name}');
  }

  Future<void> _restoreAppSettings(AppSettingsStore store) async {
    try {
      final saved = await store.load();
      if (!mounted || saved == null) return;
      final current = ref.read(appSettingsProvider);
      ref.read(appSettingsProvider.notifier).state = current.copyWith(
        textScaleFactor: saved.textScaleFactor,
        readHomeAloud: saved.readHomeAloud,
      );
      ref.read(chosenVoiceLanguageProvider.notifier).state =
          VoiceLanguage.tryFromCode(saved.voiceLanguageCode);
      if (saved.languageCode != null) {
        ref.read(localeProvider.notifier).state = Locale(saved.languageCode!);
      }
    } on Object catch (_) {}
  }

  Future<void> _restoreLaunchChoice(LaunchPreferencesStore prefsStore) async {
    try {
      final prefs = await prefsStore.load();
      if (!mounted || prefs == null) return;
      ref.read(localeProvider.notifier).state = Locale(prefs.languageCode);
      ref.read(activeProfileProvider.notifier).state = ActiveProfile(
        id: prefs.memberId,
        name: prefs.memberName,
        role: prefs.role,
        groupId: prefs.groupId,
        groupName: prefs.groupName,
      );
      _router.go(prefs.role == Role.leader ? '/l/home' : '/m/home');
    } on Object catch (_) {}
  }

  Future<void> _handleBackOnline() async {
    final count = await performPendingSync(ref);
    if (!mounted) return;
    final isTa = ref.read(localeProvider).languageCode == 'ta';
    if (ref.read(syncStateProvider) != SyncVisualState.synced) {
      _showTopToast(
        isTa
            ? 'சர்வரை அடைய முடியவில்லை. மாற்றங்கள் கைபேசியில் உள்ளன.'
            : 'Could not reach the server. Changes are saved on this phone.',
        isProblem: true,
      );
      return;
    }
    final message = count > 0
        ? (isTa
              ? 'இணையம் திரும்பியது · $count மாற்றங்கள் ஒத்திசைக்கப்பட்டன ✓'
              : 'Back online · $count '
                    '${count == 1 ? 'change' : 'changes'} synced ✓')
        : (isTa
              ? 'இணையம் திரும்பியது · அனைத்தும் ஒத்திசைக்கப்பட்டது ✓'
              : 'Back online · All data synced ✓');
    _showTopToast(message);
  }

  void _showRejectedChanges(int count) {
    final isTa = ref.read(localeProvider).languageCode == 'ta';
    _showTopToast(
      isTa
          ? '$count மாற்றத்தைச் சேமிக்க முடியவில்லை. மீண்டும் முயற்சிக்கவும்.'
          : '$count ${count == 1 ? 'change' : 'changes'} could not be '
                'saved. Please try again.',
      isProblem: true,
    );
  }

  void _showTopToast(String message, {bool isProblem = false}) {
    _topToastTimer?.cancel();
    setState(() {
      _topToastText = message;
      _topToastIsProblem = isProblem;
    });
    _topToastTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _topToastText = null);
    });
  }

  static const _tabHomes = <String, String>{
    '/l/orders': '/l/home',
    '/l/group': '/l/home',
    '/l/payments': '/l/home',
  };

  /// System back (Material 3): pushed screens pop normally (max 1 level);
  /// any non-Home member spoke opened directly (e.g. from a notification tap)
  /// returns straight to /m/home; Home leaves the app with no dialog.
  @override
  Future<bool> didPopRoute() async {
    if (_router.canPop()) return false;
    final path = _router.routeInformationProvider.value.uri.path;
    if (path.startsWith('/m/') && path != '/m/home') {
      _router.go('/m/home');
      return true;
    }
    final home = _tabHomes[path];
    if (home != null) {
      _router.go(home);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recentSyncTimer?.cancel();
    _topToastTimer?.cancel();
    _syncTimer?.cancel();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen<bool>(onlineConnectivityProvider, (prev, next) {
        if (prev == false && next == true) {
          unawaited(_handleBackOnline());
        } else if (next == false) {
          ref.read(syncStateProvider.notifier).state =
              SyncVisualState.savedLocally;
        }
      })
      ..listen<int>(rejectedSyncCountProvider, (prev, next) {
        if (next == 0) return;
        _showRejectedChanges(next);
        ref.read(rejectedSyncCountProvider.notifier).state = 0;
      })
      ..listen<Set<String>>(recentlySyncedItemIdsProvider, (prev, next) {
        if (next.isEmpty) return;
        _recentSyncTimer?.cancel();
        _recentSyncTimer = Timer(const Duration(seconds: 3), () {
          if (!mounted) return;
          ref.read(recentlySyncedItemIdsProvider.notifier).state =
              const <String>{};
        });
      });

    final locale = ref.watch(localeProvider);
    final role = ref.watch(activeProfileProvider).role;
    final settings = ref.watch(appSettingsProvider);

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: 'Kuralvi (குரல்வி)',
      theme: KuralviTheme.light(isLeaderOrWeb: role == Role.leader),
      locale: locale,
      supportedLocales: KuralviLocalizations.supportedLocales,
      localizationsDelegates: const [
        KuralviLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        var content = child;
        if (settings.textScaleFactor > 1.0 || settings.reduceMotion) {
          final mq = MediaQuery.of(context);
          final effectiveScale =
              mq.textScaler.scale(1) * settings.textScaleFactor;
          content = MediaQuery(
            data: mq.copyWith(
              textScaler: TextScaler.linear(effectiveScale),
              disableAnimations: settings.reduceMotion || mq.disableAnimations,
            ),
            child: child,
          );
        }
        final toast = _topToastText;
        if (toast == null) return content;
        return Stack(
          children: [
            content,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KuralviSpacing.s16,
                    KuralviSpacing.s12,
                    KuralviSpacing.s16,
                    0,
                  ),
                  child: Material(
                    key: const Key('back_online_sync_snackbar'),
                    color: KuralviColors.primaryDark,
                    elevation: 4,
                    borderRadius: BorderRadius.circular(
                      KuralviSpacing.radiusChip,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KuralviSpacing.s16,
                        vertical: KuralviSpacing.s12,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _topToastIsProblem
                                ? Icons.cloud_off_rounded
                                : Icons.cloud_done_rounded,
                            color: KuralviColors.onPrimary,
                            size: 18,
                          ),
                          const SizedBox(width: KuralviSpacing.s8),
                          Expanded(
                            child: Text(
                              toast,
                              style: KuralviTypography.body.copyWith(
                                color: KuralviColors.onPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      routerConfig: _router,
    );
  }
}
