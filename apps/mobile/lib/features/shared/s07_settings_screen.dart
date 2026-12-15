import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';
import 'package:kuralvi_mobile/features/shared/cloud_voice_consent.dart';
import 'package:kuralvi_mobile/widgets/voice_language_picker.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// S07 — Settings, Sync status, PIN change, Cloud AI toggle & Mocks Disclosures
/// (`docs/12` S07, `docs/16` §§3, 6).
class S07SettingsScreen extends ConsumerStatefulWidget {
  const S07SettingsScreen({super.key});

  @override
  ConsumerState<S07SettingsScreen> createState() => _S07SettingsScreenState();
}

class _S07SettingsScreenState extends ConsumerState<S07SettingsScreen> {
  bool _syncing = false;
  int _pendingCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshPendingCount());
  }

  Future<void> _refreshPendingCount() async {
    final ops = await ref.read(appDbProvider).getPendingOps();
    if (!mounted) return;
    setState(() => _pendingCount = ops.length);
  }

  Future<void> _toggleCloudAi(bool value) async {
    await setCloudAiConsent(ref, granted: value);
    if (mounted) await _refreshPendingCount();
  }

  Future<void> _runSyncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await ref.read(manualSyncActionProvider)(ref);
      await _refreshPendingCount();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _changePin() async {
    final profile = ref.read(activeProfileProvider);
    final ok = await showPinRepromptSheet(
      context,
      ref,
      verifyForMemberId: profile.id,
    );
    if (!ok || !mounted) return;
    unawaited(speakUiSummary(ref, 'PIN verified for ${profile.name}'));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    final locale = ref.watch(localeProvider);
    final settings = ref.watch(appSettingsProvider);
    final syncState = ref.watch(syncStateProvider);
    final lastSyncMs = ref.watch(lastSyncedAtMsProvider);
    ref.watch(dataRevisionProvider);

    final lastSyncedLabel = lastSyncMs == null
        ? 'Not synced yet'
        : DateTime.fromMillisecondsSinceEpoch(lastSyncMs).toLocal().toString();

    return KuralviPageScaffold(
      title: l10n.settingsTitle,
      spokenSummary: '${l10n.settingsTitle}. $_pendingCount',
      body: ListView(
        padding: kuralviScreenPadding(context),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(KuralviSpacing.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: KuralviSpacing.s8,
                    runSpacing: KuralviSpacing.s4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Sync', style: KuralviTypography.title),
                      SyncStateIcon(state: syncState),
                    ],
                  ),
                  const SizedBox(height: KuralviSpacing.s8),
                  Text(
                    'Pending ops: $_pendingCount · $lastSyncedLabel',
                    style: KuralviTypography.caption,
                  ),
                  const SizedBox(height: KuralviSpacing.s12),
                  FilledButton.icon(
                    key: const Key('s07_sync_now_btn'),
                    onPressed: _syncing ? null : _runSyncNow,
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(l10n.s07SyncNow),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: KuralviSpacing.s12),
          Card(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(KuralviSpacing.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.chooseLanguageTitle,
                        style: KuralviTypography.body,
                      ),
                      const SizedBox(height: KuralviSpacing.s8),
                      SegmentedTabs<String>(
                        selected: locale.languageCode,
                        onChanged: (code) {
                          ref.read(localeProvider.notifier).state = Locale(
                            code,
                          );
                        },
                        items: [
                          SegmentedTabItem(
                            value: 'ta',
                            label: l10n.languageTamil,
                          ),
                          SegmentedTabItem(
                            value: 'en',
                            label: l10n.languageEnglish,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: KuralviSpacing.s16),
                  child: VoiceLanguagePicker(),
                ),
                SwitchListTile(
                  title: Text(l10n.s07SpeechSpeed),
                  subtitle: Text(
                    settings.slowSpeech
                        ? l10n.s07SpeedSlow
                        : l10n.s07SpeedNormal,
                  ),
                  value: settings.slowSpeech,
                  onChanged: (v) {
                    ref.read(appSettingsProvider.notifier).state = settings
                        .copyWith(slowSpeech: v);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.all(KuralviSpacing.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${l10n.s07TextSize}: '
                        '${(settings.textScaleFactor * 100).round()}%',
                        style: KuralviTypography.body,
                      ),
                      const SizedBox(height: KuralviSpacing.s8),
                      SegmentedTabs<double>(
                        selected: settings.textScaleFactor,
                        onChanged: (scale) {
                          ref.read(appSettingsProvider.notifier).state =
                              settings.copyWith(textScaleFactor: scale);
                        },
                        items: const [
                          SegmentedTabItem(value: 1, label: '100%'),
                          SegmentedTabItem(value: 1.3, label: '130%'),
                          SegmentedTabItem(value: 2, label: '200%'),
                        ],
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  key: const Key('s07_cloud_ai_switch'),
                  title: Text(l10n.s07CloudAiToggle),
                  subtitle: Text(
                    locale.languageCode == 'ta'
                        ? ConsentTexts.cloudAiTa
                        : ConsentTexts.cloudAiEn,
                  ),
                  value: settings.cloudAiConsented,
                  onChanged: _toggleCloudAi,
                ),
                ListTile(
                  title: Text(l10n.s05Title),
                  subtitle: const Text('Tier T2 · IndicConformer-ta int8'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/s05'),
                ),
                ListTile(
                  title: Text(l10n.s07ChangePin),
                  leading: const Icon(Icons.lock_outline_rounded),
                  onTap: _changePin,
                ),
              ],
            ),
          ),
          const SizedBox(height: KuralviSpacing.s16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(KuralviSpacing.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('About', style: KuralviTypography.title),
                  const SizedBox(height: KuralviSpacing.s8),
                  const Text(
                    'UPI payments are simulated in this version. '
                    'No real money moves.',
                    style: KuralviTypography.caption,
                  ),
                  const SizedBox(height: KuralviSpacing.s8),
                  Text(
                    l10n.s07GrievanceContact,
                    style: KuralviTypography.caption,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
