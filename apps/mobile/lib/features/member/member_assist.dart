import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Skill tag that marks a member as the group's trained "Digital Sakhi":
/// a helper who can record work for another member with her spoken consent.
const String kDigitalSakhiSkill = 'digital_sakhi';

bool isDigitalSakhi(Member m) => m.skills.contains(kDigitalSakhiSkill);

/// A Digital Sakhi acting for a member on this phone. Every record made while
/// this is set is logged as assisted, with the helper as reporter.
@immutable
final class AssistedSession {
  const AssistedSession({
    required this.helperId,
    required this.helperName,
    required this.memberId,
    required this.memberName,
    required this.consentRef,
  });

  final String helperId;
  final String helperName;
  final String memberId;
  final String memberName;

  /// Consent op id recorded when the member agreed.
  final String consentRef;
}

final assistedSessionProvider = StateProvider<AssistedSession?>((_) => null);

/// Prefix stored on records made in assisted mode (audit trail).
String assistedTranscriptTag(AssistedSession s) =>
    '[Assisted by ${s.helperName} (${s.helperId})] ';

/// Orange strip shown on every member screen while a Sakhi is helping.
class AssistedBanner extends ConsumerWidget {
  const AssistedBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(assistedSessionProvider);
    if (session == null) return const SizedBox.shrink();
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    return Material(
      key: const Key('assisted_banner'),
      color: KuralviColors.assistContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            const Icon(
              Icons.support_agent_rounded,
              color: KuralviColors.assistIcon,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isTa
                    ? '${session.helperName} உதவுகிறார் · '
                          '${session.memberName} க்காக'
                    : '${session.helperName} is helping '
                          '${session.memberName}',
                style: KuralviTypography.label.copyWith(
                  color: KuralviColors.assistText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              key: const Key('assisted_end_btn'),
              onPressed: () {
                ref.read(assistedSessionProvider.notifier).state = null;
                context.go('/m01');
              },
              child: Text(isTa ? 'முடி' : 'End'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fixed bottom bar on every member screen: "Call my helper" on the left and
/// the big mic always in the same place on the right.
class MemberActionBar extends ConsumerWidget {
  const MemberActionBar({super.key});

  static const Key micKey = Key('member_mic_btn');
  static const Key helperKey = Key('member_call_helper_btn');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    return Material(
      color: KuralviColors.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: helperKey,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 56),
                    foregroundColor: KuralviColors.primaryDark,
                  ),
                  onPressed: () => unawaited(showCallHelperSheet(context, ref)),
                  icon: const Icon(Icons.support_agent_rounded, size: 26),
                  label: Text(
                    isTa ? 'உதவி அழை' : 'Call my helper',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Semantics(
                button: true,
                label: isTa ? 'பேசுங்கள்' : 'Speak',
                excludeSemantics: true,
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: FilledButton(
                    key: micKey,
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: EdgeInsets.zero,
                      backgroundColor: KuralviColors.primary,
                    ),
                    onPressed: () =>
                        unawaited(context.push('/m/speak?intent=general')),
                    child: const Icon(Icons.mic_rounded, size: 36),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Helpers a member can ring: her leader plus every Digital Sakhi.
Future<List<Member>> loadHelpers(WidgetRef ref) async {
  final repo = ref.read(kuralviRepositoryProvider);
  final shg = await repo.getShg();
  final members = await repo.getMembers();
  final me = ref.read(activeProfileProvider).id;
  return [
    for (final m in members)
      if (m.id != me &&
          (m.id == shg.leaderId ||
              m.role == MemberRole.leader ||
              isDigitalSakhi(m)))
        m,
  ];
}

String _helperRole(Member h, {required bool isTa}) =>
    h.role == MemberRole.leader ? (isTa ? 'தலைவி' : 'Leader') : 'Digital Sakhi';

/// Bottom sheet listing helpers with one big call button each.
Future<void> showCallHelperSheet(BuildContext context, WidgetRef ref) async {
  final isTa = ref.read(localeProvider).languageCode == 'ta';
  final List<Member> helpers;
  try {
    helpers = await loadHelpers(ref);
  } on Object catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isTa ? 'உதவியாளர்களை ஏற்ற முடியவில்லை.' : "Couldn't load helpers.",
        ),
      ),
    );
    return;
  }
  if (!context.mounted) return;
  unawaited(
    speakUiSummary(ref, isTa ? 'யாரை அழைக்க வேண்டும்?' : 'Who should I call?'),
  );
  final picked = await showModalBottomSheet<Member>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(KuralviSpacing.s16),
        child: Column(
          key: const Key('helper_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isTa ? 'உதவிக்கு அழைக்கவும்' : 'Call for help',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: KuralviSpacing.s12),
            if (helpers.isEmpty)
              Text(isTa ? 'உதவியாளர் இல்லை' : 'No helper set up yet')
            else
              for (final h in helpers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FilledButton.tonalIcon(
                    key: Key('helper_call_${h.id}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 64),
                      alignment: Alignment.centerLeft,
                    ),
                    onPressed: () => Navigator.of(ctx).pop(h),
                    icon: const Icon(Icons.phone_rounded, size: 28),
                    label: Text(
                      '${h.name} · ${_helperRole(h, isTa: isTa)}',
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                ),
          ],
        ),
      ),
    ),
  );
  if (picked == null || picked.phone.trim().isEmpty) return;
  await ref.read(phoneDialerProvider)(picked.phone.trim());
}

/// Reads [text] aloud once, shortly after a member screen settles, when the
/// member has turned on "Read screens aloud". Waits for loading text to
/// settle so it speaks the real summary, not a placeholder.
class MemberAutoSpeak extends ConsumerStatefulWidget {
  const MemberAutoSpeak({required this.text, required this.child, super.key});

  final String text;
  final Widget child;

  @override
  ConsumerState<MemberAutoSpeak> createState() => _MemberAutoSpeakState();
}

class _MemberAutoSpeakState extends ConsumerState<MemberAutoSpeak> {
  static const Duration _settle = Duration(milliseconds: 900);
  Timer? _timer;
  bool _spoken = false;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(covariant MemberAutoSpeak oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _arm();
  }

  void _arm() {
    if (_spoken || !ref.read(appSettingsProvider).readHomeAloud) return;
    _timer?.cancel();
    _timer = Timer(_settle, () {
      if (!mounted || _spoken) return;
      _spoken = true;
      unawaited(speakUiSummary(ref, widget.text));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
