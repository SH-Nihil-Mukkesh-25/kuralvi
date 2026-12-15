import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';
import 'package:kuralvi_mobile/core/voice/voice_language.dart';
import 'package:kuralvi_mobile/data/repositories/repositories.dart';
import 'package:kuralvi_mobile/features/shared/cloud_voice_consent.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Picks the language the app listens to and speaks. Each choice is written in
/// its own script, so nobody has to read another language to find theirs.
class VoiceLanguagePicker extends ConsumerWidget {
  const VoiceLanguagePicker({this.showConsentSwitch = false, super.key});

  /// Shows the cloud voice switch here, on screens that do not have one.
  final bool showConsentSwitch;

  Future<void> _choose(WidgetRef ref, VoiceLanguage language) async {
    ref.read(chosenVoiceLanguageProvider.notifier).state = language;
    final settings = ref.read(appSettingsProvider);
    await ref
        .read(appSettingsStoreProvider)
        .save(
          PersistedAppSettings(
            textScaleFactor: settings.textScaleFactor,
            readHomeAloud: settings.readHomeAloud,
            languageCode: ref.read(localeProvider).languageCode,
            voiceLanguageCode: language.code,
          ),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final selected = ref.watch(voiceLanguageProvider);
    final consented = ref.watch(appSettingsProvider).cloudAiConsented;
    final needsCloud = !selected.hasCommandRules && !consented;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          isTa ? 'குரல் மொழி' : 'Voice language',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: KuralviSpacing.s8),
        Wrap(
          spacing: KuralviSpacing.s8,
          runSpacing: KuralviSpacing.s8,
          children: [
            for (final language in VoiceLanguage.values)
              ChoiceChip(
                key: Key('voice_language_${language.code}'),
                label: Text(language.nativeName),
                selected: language == selected,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => unawaited(_choose(ref, language)),
              ),
          ],
        ),
        if (needsCloud) ...[
          const SizedBox(height: KuralviSpacing.s8),
          Text(
            isTa
                ? 'இந்த மொழிக்கு ஆன்லைன் குரல் தேவை. அதை இயக்கவும்.'
                : 'This language needs online voice. Please turn it on.',
            key: const Key('voice_language_needs_cloud'),
            style: KuralviTypography.caption,
          ),
        ],
        if (showConsentSwitch)
          SwitchListTile(
            key: const Key('voice_cloud_consent_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              isTa ? 'ஆன்லைன் குரல் (Sarvam AI)' : 'Online voice (Sarvam AI)',
            ),
            subtitle: Text(
              isTa ? ConsentTexts.cloudAiTa : ConsentTexts.cloudAiEn,
            ),
            value: consented,
            onChanged: (value) =>
                unawaited(setCloudAiConsent(ref, granted: value)),
          ),
      ],
    );
  }
}
