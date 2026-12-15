import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// S04 — Purpose-specific Tamil DPDP consent screen (`docs/12` S04, `docs/16`
/// §3, `FR-14`). Audio disclosure plays fully before decision buttons enable;
/// optional `cloud_ai` consent explicitly names Groq and Lyzr.
class S04VoiceConsentScreen extends ConsumerStatefulWidget {
  const S04VoiceConsentScreen({
    this.playbackDelay = const Duration(milliseconds: 250),
    super.key,
  });

  final Duration playbackDelay;

  @override
  ConsumerState<S04VoiceConsentScreen> createState() =>
      _S04VoiceConsentScreenState();
}

class _S04VoiceConsentScreenState extends ConsumerState<S04VoiceConsentScreen> {
  bool _audioFinished = false;
  bool _cloudAiChecked = false;
  bool _saving = false;
  Timer? _unlockTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _playDisclosure());
  }

  @override
  void dispose() {
    _unlockTimer?.cancel();
    super.dispose();
  }

  Future<void> _playDisclosure() async {
    _unlockTimer?.cancel();
    if (mounted) setState(() => _audioFinished = false);

    final isTamil = ref.read(localeProvider).languageCode == 'ta';
    final fullText = isTamil
        ? '${ConsentTexts.coreRecordsTa} ${ConsentTexts.cloudAiTa}'
        : '${ConsentTexts.coreRecordsEn} ${ConsentTexts.cloudAiEn}';
    await speakUiSummary(ref, fullText);

    if (widget.playbackDelay == Duration.zero) {
      if (mounted) setState(() => _audioFinished = true);
      return;
    }

    _unlockTimer = Timer(widget.playbackDelay, () {
      if (mounted) setState(() => _audioFinished = true);
    });
  }

  Future<void> _accept({required ConsentMethod method}) async {
    if (!_audioFinished || _saving) return;
    setState(() => _saving = true);
    try {
      final profile = ref.read(activeProfileProvider);
      final db = ref.read(appDbProvider);
      final writer = ref.read(opWriterProvider);
      if (await db.getGroupById(profile.groupId) == null) {
        await writer.createGroup(
          id: profile.groupId,
          profileId: profile.id,
          name: profile.groupName,
          village: 'Thondamuthur',
          district: 'Coimbatore',
          state: 'Tamil Nadu',
          settingsJson:
              '{"fairness_cap_bps":1500,"dispute_window_seconds":120}',
        );
      }

      final svc = ref.read(consentServiceProvider);
      await svc.grantConsent(
        actorProfileId: profile.id,
        groupId: profile.groupId,
        memberId: profile.id,
        purpose: ConsentPurpose.coreRecords,
        method: method,
        transcript: method == ConsentMethod.voice
            ? 'ஆம் (${ConsentTexts.coreRecordsTa})'
            : ConsentTexts.coreRecordsTa,
      );
      if (_cloudAiChecked) {
        await svc.grantConsent(
          actorProfileId: profile.id,
          groupId: profile.groupId,
          memberId: profile.id,
          purpose: ConsentPurpose.cloudAi,
          method: method,
          transcript: ConsentTexts.cloudAiTa,
        );
      }
      ref.read(appSettingsProvider.notifier).state = ref
          .read(appSettingsProvider)
          .copyWith(cloudAiConsented: _cloudAiChecked);
      if (_cloudAiChecked) {
        unawaited(uploadCloudConsent(ref, granted: true));
      }
      if (!mounted) return;
      context.go('/s05');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _decline() {
    if (!_audioFinished || _saving) return;
    context.go('/s01');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    final isTamil = ref.watch(localeProvider).languageCode == 'ta';
    final coreText = isTamil
        ? ConsentTexts.coreRecordsTa
        : ConsentTexts.coreRecordsEn;
    final cloudText = isTamil ? ConsentTexts.cloudAiTa : ConsentTexts.cloudAiEn;

    return KuralviPageScaffold(
      title: l10n.s04Title,
      spokenSummary: '$coreText $cloudText',
      body: ListView(
        padding: kuralviScreenPadding(context),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(KuralviSpacing.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        radius: 24,
                        backgroundColor: KuralviColors.primary100,
                        child: Icon(
                          Icons.verified_user_rounded,
                          color: KuralviColors.primary500,
                        ),
                      ),
                      const SizedBox(width: KuralviSpacing.s12),
                      Expanded(
                        child: Text(
                          l10n.s04Title,
                          style: KuralviTypography.title,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: KuralviSpacing.s12),
                  Text(coreText, style: KuralviTypography.body),
                  const SizedBox(height: KuralviSpacing.s8),
                  if (!_audioFinished)
                    Text(
                      l10n.s04ListeningNotice,
                      style: KuralviTypography.caption.copyWith(
                        color: KuralviColors.warning500,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  const SizedBox(height: KuralviSpacing.s8),
                  OutlinedButton.icon(
                    onPressed: _playDisclosure,
                    icon: const Icon(Icons.volume_up_rounded),
                    label: Text(l10n.s04ReplayAudio),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: KuralviSpacing.s12),
          CheckboxListTile(
            key: const Key('s04_cloud_ai_checkbox'),
            value: _cloudAiChecked,
            onChanged: (v) => setState(() => _cloudAiChecked = v ?? false),
            title: Text(l10n.s04CloudAiCheckbox, style: KuralviTypography.body),
            subtitle: Text(cloudText, style: KuralviTypography.caption),
          ),
          const SizedBox(height: KuralviSpacing.s16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('s04_decline_btn'),
                  onPressed: _audioFinished && !_saving ? _decline : null,
                  child: Text(l10n.s04DeclineButton),
                ),
              ),
              const SizedBox(width: KuralviSpacing.s12),
              Expanded(
                child: FilledButton(
                  key: const Key('s04_agree_btn'),
                  onPressed: _audioFinished && !_saving
                      ? () => _accept(method: ConsentMethod.tap)
                      : null,
                  child: Text(l10n.s04AgreeButton),
                ),
              ),
            ],
          ),
          const SizedBox(height: KuralviSpacing.s12),
          Center(
            child: ActionChip(
              avatar: const Icon(Icons.mic_rounded, size: 18),
              label: Text(l10n.s04SayYesHint),
              onPressed: _audioFinished && !_saving
                  ? () => _accept(method: ConsentMethod.voice)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
