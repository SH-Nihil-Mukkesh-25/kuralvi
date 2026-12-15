import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/data/repositories/launch_preferences.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';
import 'package:kuralvi_mobile/widgets/voice_language_picker.dart';

/// "Me" spoke screen (`/m/me`): replaces the member drawer.
/// Opened from the avatar on Home.
class M12MeScreen extends ConsumerWidget {
  const M12MeScreen({super.key});

  static const List<double> _scales = <double>[1, 1.2, 1.4];

  Future<String> _loadPhone(WidgetRef ref, ActiveProfile profile) async {
    try {
      final members = await ref.read(kuralviRepositoryProvider).getMembers();
      for (final m in members) {
        if (m.id == profile.id && m.phone.trim().isNotEmpty) {
          return m.phone;
        }
      }
    } on Object catch (_) {}
    try {
      final dbMember = await ref.read(appDbProvider).getMemberById(profile.id);
      if (dbMember != null && dbMember.phoneE164.trim().isNotEmpty) {
        return dbMember.phoneE164;
      }
    } on Object catch (_) {}
    return '';
  }

  Future<void> _persistSettings(
    WidgetRef ref, {
    required double textScaleFactor,
    required bool readHomeAloud,
    required String languageCode,
  }) async {
    await ref
        .read(appSettingsStoreProvider)
        .save(
          PersistedAppSettings(
            textScaleFactor: textScaleFactor,
            readHomeAloud: readHomeAloud,
            languageCode: languageCode,
            voiceLanguageCode: ref.read(chosenVoiceLanguageProvider)?.code,
          ),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(activeProfileProvider);
    final settings = ref.watch(appSettingsProvider);
    final lang = ref.watch(localeProvider).languageCode;
    final isTa = lang == 'ta';

    String t(String en, String ta) => isTa ? ta : en;

    final found = _scales.indexOf(settings.textScaleFactor);
    final scaleIndex = found < 0 ? 0 : found;

    return FutureBuilder<String>(
      future: _loadPhone(ref, profile),
      builder: (context, snapshot) {
        final phone = snapshot.data ?? '';
        final spokenSummary = phone.isEmpty
            ? '${profile.name}. ${profile.groupName}.'
            : '${profile.name}. ${profile.groupName}. $phone.';

        return KuralviPageScaffold(
          title: t('Me', 'நான்'),
          spokenSummary: spokenSummary,
          body: SingleChildScrollView(
            padding: memberScreenPadding(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(KuralviSpacing.s16),
                  decoration: BoxDecoration(
                    color: memberMintBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: KuralviColors.border),
                  ),
                  child: Row(
                    children: [
                      MemberAvatar(name: profile.name, size: 64),
                      const SizedBox(width: KuralviSpacing.s16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.name,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(
                              profile.groupName,
                              style: memberBody16.copyWith(
                                color: KuralviColors.textSecondary,
                              ),
                            ),
                            if (phone.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                phone,
                                key: const Key('m12_phone'),
                                style: memberBody16.copyWith(
                                  color: KuralviColors.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: KuralviSpacing.s24),
                Text(
                  t('Language', 'மொழி'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: KuralviSpacing.s12),
                SegmentedTabs<String>(
                  selected: isTa ? 'ta' : 'en',
                  onChanged: (code) {
                    ref.read(localeProvider.notifier).state = Locale(code);
                    unawaited(
                      _persistSettings(
                        ref,
                        textScaleFactor: settings.textScaleFactor,
                        readHomeAloud: settings.readHomeAloud,
                        languageCode: code,
                      ),
                    );
                  },
                  items: const [
                    SegmentedTabItem(value: 'ta', label: 'தமிழ்'),
                    SegmentedTabItem(value: 'en', label: 'English'),
                  ],
                ),
                const SizedBox(height: KuralviSpacing.s24),
                Text(
                  t('Text size', 'எழுத்து அளவு'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: KuralviSpacing.s12),
                SegmentedTabs<int>(
                  selected: scaleIndex,
                  onChanged: (i) {
                    final nextScale = _scales[i];
                    ref.read(appSettingsProvider.notifier).state = settings
                        .copyWith(textScaleFactor: nextScale);
                    unawaited(
                      _persistSettings(
                        ref,
                        textScaleFactor: nextScale,
                        readHomeAloud: settings.readHomeAloud,
                        languageCode: lang,
                      ),
                    );
                  },
                  items: [
                    SegmentedTabItem(value: 0, label: t('Normal', 'சாதாரணம்')),
                    SegmentedTabItem(value: 1, label: t('Large', 'பெரியது')),
                    SegmentedTabItem(
                      value: 2,
                      label: t('Extra large', 'மிகப் பெரியது'),
                    ),
                  ],
                ),
                const SizedBox(height: KuralviSpacing.s16),
                SwitchListTile(
                  key: const Key('m12_read_home_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    t(
                      'Read every screen aloud when it opens',
                      'ஒவ்வொரு திரையும் திறக்கும்போது வாசி',
                    ),
                    style: memberBody18,
                  ),
                  value: settings.readHomeAloud,
                  onChanged: (v) {
                    ref.read(appSettingsProvider.notifier).state = settings
                        .copyWith(readHomeAloud: v);
                    unawaited(
                      _persistSettings(
                        ref,
                        textScaleFactor: settings.textScaleFactor,
                        readHomeAloud: v,
                        languageCode: lang,
                      ),
                    );
                  },
                ),
                SwitchListTile(
                  key: const Key('m12_slow_speech_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    t('Speak slowly', 'மெதுவாகப் பேசு'),
                    style: memberBody18,
                  ),
                  value: settings.slowSpeech,
                  onChanged: (v) {
                    ref.read(appSettingsProvider.notifier).state = settings
                        .copyWith(slowSpeech: v);
                    unawaited(
                      speakUiSummary(
                        ref,
                        t('This is how I will speak.', 'இப்படிப் பேசுவேன்.'),
                      ),
                    );
                  },
                ),
                const SizedBox(height: KuralviSpacing.s16),
                const VoiceLanguagePicker(showConsentSwitch: true),
                const SizedBox(height: KuralviSpacing.s8),
                const Divider(),
                const SizedBox(height: KuralviSpacing.s8),
                ListTile(
                  key: const Key('m12_help'),
                  minTileHeight: 56,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.help_outline_rounded,
                    size: 28,
                    color: KuralviColors.primary,
                  ),
                  title: Text(
                    t('Help videos', 'உதவி வீடியோக்கள்'),
                    style: memberBody18,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 28),
                  onTap: () => unawaited(context.push('/help')),
                ),
                ListTile(
                  key: const Key('m12_ivr'),
                  minTileHeight: 56,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.phone_missed_rounded,
                    size: 28,
                    color: KuralviColors.primary,
                  ),
                  title: Text(
                    t(
                      'Missed-call line (Simulated)',
                      'மிஸ்டு கால் வரி (மாதிரி)',
                    ),
                    style: memberBody18,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 28),
                  onTap: () => unawaited(context.push('/ivr')),
                ),
                const SizedBox(height: KuralviSpacing.s24),
                FilledButton.tonal(
                  key: const Key('m12_logout'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 56),
                    textStyle: KuralviTypography.subtitle.copyWith(
                      fontSize: 18,
                    ),
                  ),
                  onPressed: () =>
                      unawaited(_confirmLogout(context, ref, isTa)),
                  child: Text(t('Log out', 'வெளியேறு')),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmLogout(
    BuildContext context,
    WidgetRef ref,
    bool isTa,
  ) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(KuralviSpacing.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isTa ? 'வெளியேறவா?' : 'Log out?',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: KuralviSpacing.s8),
              Text(
                isTa
                    ? 'உங்கள் தகவல் இந்த போனில் இருக்கும்.'
                    : 'Your data stays on this phone.',
                style: memberBody18,
              ),
              const SizedBox(height: KuralviSpacing.s24),
              FilledButton(
                key: const Key('m12_logout_confirm'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                  textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(isTa ? 'வெளியேறு' : 'Log out'),
              ),
              const SizedBox(height: KuralviSpacing.s16),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                ),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(isTa ? 'வேண்டாம்' : 'Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    unawaited(logOutToRoleScreen(context, ref));
  }
}
