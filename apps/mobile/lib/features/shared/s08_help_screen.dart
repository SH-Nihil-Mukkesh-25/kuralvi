import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// S08 — Help screen with three 20 s audio+animation placeholder tutorials
/// and contact leader button (`docs/12` S08).
class S08HelpScreen extends ConsumerStatefulWidget {
  const S08HelpScreen({super.key});

  @override
  ConsumerState<S08HelpScreen> createState() => _S08HelpScreenState();
}

class _S08HelpScreenState extends ConsumerState<S08HelpScreen> {
  int? _playingClipIndex;

  void _playClip(int index, String script) {
    setState(() => _playingClipIndex = index);
    unawaited(speakUiSummary(ref, script));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    final isTamil = ref.watch(localeProvider).languageCode == 'ta';
    final clips = <({String title, String script, IconData icon})>[
      (
        title: l10n.s08ClipReport,
        script: isTamil
            ? 'முகப்பில் மைக் பொத்தானை அழுத்தி இன்று முடித்த பைகளைச் '
                  'சொல்லுங்கள்.'
            : 'Tap the mic button and speak how many bags you finished today.',
        icon: Icons.mic_rounded,
      ),
      (
        title: l10n.s08ClipEarnings,
        script: isTamil
            ? 'சம்பளம் பக்கத்தில் உங்கள் மொத்தத் தொகை மற்றும் கணக்கு '
                  'விவரங்களைப் பார்க்கலாம்.'
            : 'Open Earnings to see and hear every unit multiplied by your '
                  'rate.',
        icon: Icons.currency_rupee_rounded,
      ),
      (
        title: l10n.s08ClipDispute,
        script: isTamil
            ? 'கணக்கு தவறாக இருந்தால் பிரச்சனை எழுப்பு பொத்தானை அழுத்தி '
                  'உண்மை எண்ணிக்கையைச் சொல்லுங்கள்.'
            : 'Tap Problem on a payout line to speak your actual count '
                  'cleanly.',
        icon: Icons.report_problem_outlined,
      ),
    ];

    return KuralviPageScaffold(
      title: l10n.helpTitle,
      spokenSummary: l10n.helpTitle,
      body: ListView(
        padding: kuralviScreenPadding(context),
        children: [
          for (var i = 0; i < clips.length; i += 1) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(KuralviSpacing.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(clips[i].icon, color: KuralviColors.primary500),
                        const SizedBox(width: KuralviSpacing.s12),
                        Expanded(
                          child: Text(
                            clips[i].title,
                            style: KuralviTypography.body,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: KuralviSpacing.s8),
                    Text(clips[i].script, style: KuralviTypography.caption),
                    const SizedBox(height: KuralviSpacing.s12),
                    if (_playingClipIndex == i) const KProgressBar(value: 0.6),
                    const SizedBox(height: KuralviSpacing.s8),
                    OutlinedButton.icon(
                      onPressed: () => _playClip(i, clips[i].script),
                      icon: Icon(
                        _playingClipIndex == i
                            ? Icons.graphic_eq_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      label: Text(l10n.m10Play),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: KuralviSpacing.s12),
          ],
          FilledButton.icon(
            onPressed: () {
              unawaited(speakUiSummary(ref, 'tel:+919840010001 (Kavitha)'));
            },
            icon: const Icon(Icons.call_rounded),
            label: Text('${l10n.s08ContactLeader} · +91 98400 10001'),
          ),
          const SizedBox(height: KuralviSpacing.s12),
          OutlinedButton.icon(
            key: const Key('s08_ivr_btn'),
            onPressed: () => unawaited(context.push('/ivr')),
            icon: const Icon(Icons.phone_missed_rounded),
            label: const Text('Missed-call line (Simulated)'),
          ),
        ],
      ),
    );
  }
}
