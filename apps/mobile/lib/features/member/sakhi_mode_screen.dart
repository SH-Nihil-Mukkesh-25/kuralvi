import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_assist.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Digital Sakhi assisted mode: a trained helper unlocks with her own PIN,
/// picks the member she is helping, and records that member's spoken "yes"
/// as assisted consent (helper as witness) before acting for her.
class SakhiModeScreen extends ConsumerStatefulWidget {
  const SakhiModeScreen({super.key});

  @override
  ConsumerState<SakhiModeScreen> createState() => _SakhiModeScreenState();
}

class _SakhiModeScreenState extends ConsumerState<SakhiModeScreen> {
  List<Member> _members = const <Member>[];
  bool _loading = true;
  String? _errorText;
  Member? _helper;
  Member? _member;
  bool _saving = false;

  bool get _isTa => ref.read(localeProvider).languageCode == 'ta';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final members = await ref.read(kuralviRepositoryProvider).getMembers();
      if (!mounted) return;
      setState(() {
        _members = members;
        _loading = false;
      });
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = _isTa
            ? 'உறுப்பினர்களை ஏற்ற முடியவில்லை.'
            : "Couldn't load members.";
      });
    }
  }

  Future<void> _pickHelper(Member helper) async {
    final verified = await showPinRepromptSheet(
      context,
      ref,
      verifyForMemberId: helper.id,
    );
    if (!verified || !mounted) return;
    setState(() {
      _helper = helper;
      _errorText = null;
    });
    unawaited(
      speakUiSummary(
        ref,
        _isTa ? 'யாருக்கு உதவுகிறீர்கள்?' : 'Who are you helping?',
      ),
    );
  }

  void _pickMember(Member member) {
    setState(() => _member = member);
    unawaited(speakUiSummary(ref, _consentQuestion(member, _helper!)));
  }

  String _consentQuestion(Member member, Member helper) => _isTa
      ? '${member.name}, உங்கள் வேலையை ${helper.name} பதிவு செய்யலாமா?'
      : '${member.name}, may ${helper.name} record your work for you?';

  Future<void> _memberAgreed() async {
    final helper = _helper;
    final member = _member;
    if (helper == null || member == null || _saving) return;
    setState(() => _saving = true);
    final profile = ref.read(activeProfileProvider);
    final res = await ref
        .read(consentServiceProvider)
        .grantConsent(
          actorProfileId: helper.id,
          groupId: profile.groupId,
          memberId: member.id,
          purpose: ConsentPurpose.coreRecords,
          method: ConsentMethod.assisted,
          witnessProfileId: helper.id,
          transcript:
              'ஆம் (${member.name} agreed aloud; Digital Sakhi ${helper.name})',
        );
    if (!mounted) return;
    switch (res) {
      case Err(:final error):
        setState(() {
          _saving = false;
          _errorText = error.message;
        });
      case Ok(:final value):
        _startSession(helper, member, value, profile);
    }
  }

  void _startSession(
    Member helper,
    Member member,
    String consentRef,
    ActiveProfile profile,
  ) {
    ref.read(assistedSessionProvider.notifier).state = AssistedSession(
      helperId: helper.id,
      helperName: helper.name,
      memberId: member.id,
      memberName: member.name,
      consentRef: consentRef,
    );
    ref.read(activeProfileProvider.notifier).state = ActiveProfile(
      id: member.id,
      name: member.name,
      role: Role.member,
      groupId: profile.groupId,
      groupName: profile.groupName,
    );
    ref.read(dataRevisionProvider.notifier).state += 1;
    context.go('/m/home');
  }

  void _memberRefused() {
    setState(() => _member = null);
    unawaited(
      speakUiSummary(
        ref,
        _isTa ? 'சரி. எதுவும் பதிவு செய்யப்படவில்லை.' : 'Okay. Nothing saved.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final helper = _helper;
    final member = _member;
    return KuralviPageScaffold(
      title: isTa ? 'டிஜிட்டல் சகி உதவி' : 'Digital Sakhi help',
      spokenSummary: isTa
          ? 'உதவுபவர் யார்? உங்கள் பெயரைத் தொடுங்கள்.'
          : 'Who is helping? Tap your name.',
      body: ListView(
        padding: kuralviScreenPadding(context),
        children: [
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (member != null && helper != null)
            _ConsentStep(
              question: _consentQuestion(member, helper),
              isTa: isTa,
              saving: _saving,
              onYes: () => unawaited(_memberAgreed()),
              onNo: _memberRefused,
            )
          else if (helper != null)
            ..._memberStep(helper, isTa: isTa)
          else
            ..._helperStep(isTa: isTa),
          if (_errorText != null) ...[
            const SizedBox(height: KuralviSpacing.s12),
            Text(
              _errorText!,
              style: KuralviTypography.body.copyWith(
                color: KuralviColors.danger,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _helperStep({required bool isTa}) {
    final helpers = _members.where(isDigitalSakhi).toList();
    return [
      Text(
        isTa ? 'உதவுபவர் யார்?' : 'Who is helping?',
        style: KuralviTypography.title,
      ),
      const SizedBox(height: KuralviSpacing.s4),
      Text(
        isTa
            ? 'பயிற்சி பெற்ற சகி மட்டும். உங்கள் PIN தேவை.'
            : 'Trained Sakhis only. Your own PIN is needed.',
        style: KuralviTypography.caption,
      ),
      const SizedBox(height: KuralviSpacing.s12),
      if (helpers.isEmpty)
        Text(isTa ? 'சகி இல்லை' : 'No Digital Sakhi set up yet')
      else
        for (final h in helpers)
          _PersonButton(
            key: Key('sakhi_helper_${h.id}'),
            name: h.name,
            icon: Icons.support_agent_rounded,
            onTap: () => unawaited(_pickHelper(h)),
          ),
    ];
  }

  List<Widget> _memberStep(Member helper, {required bool isTa}) {
    final others = _members
        .where((m) => m.id != helper.id && m.role == MemberRole.member)
        .toList();
    return [
      Text(
        isTa ? 'யாருக்கு உதவுகிறீர்கள்?' : 'Who are you helping?',
        style: KuralviTypography.title,
      ),
      const SizedBox(height: KuralviSpacing.s12),
      for (final m in others)
        _PersonButton(
          key: Key('sakhi_member_${m.id}'),
          name: m.name,
          icon: Icons.person_rounded,
          onTap: () => _pickMember(m),
        ),
    ];
  }
}

class _PersonButton extends StatelessWidget {
  const _PersonButton({
    required this.name,
    required this.icon,
    required this.onTap,
    super.key,
  });

  final String name;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: KuralviSpacing.s8),
      child: FilledButton.tonalIcon(
        style: FilledButton.styleFrom(
          minimumSize: const Size(double.infinity, 64),
          alignment: Alignment.centerLeft,
        ),
        onPressed: onTap,
        icon: Icon(icon, size: 28),
        label: Text(name, style: const TextStyle(fontSize: 18)),
      ),
    );
  }
}

class _ConsentStep extends StatelessWidget {
  const _ConsentStep({
    required this.question,
    required this.isTa,
    required this.saving,
    required this.onYes,
    required this.onNo,
  });

  final String question;
  final bool isTa;
  final bool saving;
  final VoidCallback onYes;
  final VoidCallback onNo;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(
          Icons.record_voice_over_rounded,
          size: 48,
          color: KuralviColors.primaryDark,
        ),
        const SizedBox(height: KuralviSpacing.s12),
        Text(
          question,
          key: const Key('sakhi_consent_question'),
          style: KuralviTypography.title,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: KuralviSpacing.s8),
        Text(
          isTa
              ? 'அவர் தானே "ஆம்" என்று சொன்னால் மட்டும் தொடவும்.'
              : 'Tap yes only if she says "yes" herself.',
          style: KuralviTypography.caption,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: KuralviSpacing.s16),
        FilledButton.icon(
          key: const Key('sakhi_consent_yes'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 64)),
          onPressed: saving ? null : onYes,
          icon: const Icon(Icons.check_circle_rounded, size: 28),
          label: Text(isTa ? 'ஆம் என்றார்' : 'She said yes'),
        ),
        const SizedBox(height: KuralviSpacing.s8),
        OutlinedButton.icon(
          key: const Key('sakhi_consent_no'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: saving ? null : onNo,
          icon: const Icon(Icons.close_rounded),
          label: Text(isTa ? 'இல்லை என்றார்' : 'She said no'),
        ),
      ],
    );
  }
}
