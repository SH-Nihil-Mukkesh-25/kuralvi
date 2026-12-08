import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// M01 — Shared-phone profile picker with 96 dp avatar tiles and 4-digit
/// Argon2id PIN unlock + 3-strike 30 s lockout (`docs/12` M01, `FR-12`).
class M01ProfilePickerScreen extends ConsumerStatefulWidget {
  const M01ProfilePickerScreen({super.key});

  @override
  ConsumerState<M01ProfilePickerScreen> createState() =>
      _M01ProfilePickerScreenState();
}

class _M01ProfilePickerScreenState
    extends ConsumerState<M01ProfilePickerScreen> {
  List<MemberData> _members = const <MemberData>[];
  String? _selectedMemberId;
  String? _errorText;
  bool _locked = false;
  int _pinKey = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadProfiles());
  }

  Future<void> _loadProfiles() async {
    final active = ref.read(activeProfileProvider);
    final list = await ref
        .read(appDbProvider)
        .getMembersForGroup(active.groupId);
    if (!mounted) return;
    setState(() {
      _members = list;
      if (list.isNotEmpty && _selectedMemberId == null) {
        _selectedMemberId = list.first.id;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l10n = KuralviLocalizations.of(context);
      unawaited(speakUiSummary(ref, l10n.m01Title));
    });
  }

  Future<void> _handlePinCompleted(String pin) async {
    final l10n = KuralviLocalizations.of(context);
    final selectedId = _selectedMemberId;
    if (selectedId == null) return;

    final member = _members.where((m) => m.id == selectedId).firstOrNull;
    if (member == null) {
      context.go('/m/home');
      return;
    }

    final result = await ref
        .read(pinAuthServiceProvider)
        .verifyMemberPin(memberId: member.id, pin: pin);
    if (!mounted) return;

    if (!result.ok) {
      final msg = result.locked
          ? l10n.m01PinLocked(result.remainingSeconds)
          : (result.errorMessage ?? l10n.micErrorRetry);
      unawaited(speakUiSummary(ref, msg));
      setState(() {
        _errorText = msg;
        _locked = result.locked;
        _pinKey += 1;
      });
      return;
    }

    final role = Role.values.firstWhere(
      (r) => r.name == member.role,
      orElse: () => Role.member,
    );
    final group = await ref.read(appDbProvider).getGroupById(member.groupId);
    if (!mounted) return;
    ref.read(activeProfileProvider.notifier).state = ActiveProfile(
      id: member.id,
      name: member.displayName,
      role: role,
      groupId: member.groupId,
      groupName: group?.name ?? 'Mullai SHG',
      voiceNameAudioRef: member.voiceNameAudioRef,
    );
    ref.read(dataRevisionProvider.notifier).state += 1;

    final target = (role == Role.leader || role == Role.operator)
        ? '/l/home'
        : '/m/home';
    context.go(target);
  }

  Future<void> _leaderResetSelectedPin() async {
    final targetId = _selectedMemberId;
    if (targetId == null) return;
    final leader = _members
        .where((m) => m.role == Role.leader.name)
        .firstOrNull;
    if (leader == null) return;

    final verified = await showPinRepromptSheet(
      context,
      ref,
      verifyForMemberId: leader.id,
    );
    if (!verified || !mounted) return;

    final res = await ref
        .read(pinAuthServiceProvider)
        .resetMemberPin(
          leaderId: leader.id,
          targetMemberId: targetId,
          newPin: '1234',
        );
    if (!mounted) return;
    if (res is Ok<void>) {
      setState(() {
        _locked = false;
        _errorText = 'PIN reset to 1234 by ${leader.displayName}';
        _pinKey += 1;
      });
      unawaited(speakUiSummary(ref, _errorText!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    ref.watch(dataRevisionProvider);

    return KuralviPageScaffold(
      title: l10n.m01Title,
      spokenSummary: l10n.m01Title,
      body: ListView(
        padding: kuralviScreenPadding(context),
        children: [
          Wrap(
            spacing: KuralviSpacing.s12,
            runSpacing: KuralviSpacing.s12,
            children: [
              if (_members.isEmpty)
                for (final entry in const [
                  ('mem_meena', 'Meena', Role.member),
                  ('mem_revathi', 'Revathi', Role.member),
                  ('mem_kavitha', 'Kavitha', Role.leader),
                ])
                  _AvatarTile(
                    id: entry.$1,
                    name: entry.$2,
                    roleLabel: entry.$3.name,
                    selected: _selectedMemberId == entry.$1,
                    onTap: () {
                      setState(() {
                        _selectedMemberId = entry.$1;
                        _errorText = null;
                        _locked = false;
                      });
                    },
                  )
              else
                for (final m in _members)
                  _AvatarTile(
                    id: m.id,
                    name: m.displayName,
                    roleLabel: m.role,
                    selected: _selectedMemberId == m.id,
                    onTap: () {
                      setState(() {
                        _selectedMemberId = m.id;
                        _errorText = null;
                        _locked = false;
                        _pinKey += 1;
                      });
                      unawaited(speakUiSummary(ref, m.displayNameTa));
                    },
                  ),
              _AddTile(
                label: l10n.m01AddProfile,
                onTap: () => context.push('/s03'),
              ),
            ],
          ),
          const SizedBox(height: KuralviSpacing.s20),
          if (_selectedMemberId != null)
            PinPad(
              key: ValueKey<String>('${_selectedMemberId}_$_pinKey'),
              errorText: _errorText,
              onSpokenCount: (msg) {
                ref.read(lastSpokenTextProvider.notifier).state = msg;
              },
              onCompleted: _handlePinCompleted,
            ),
          if (_locked) ...[
            const SizedBox(height: KuralviSpacing.s12),
            OutlinedButton.icon(
              key: const Key('m01_leader_reset_btn'),
              onPressed: _leaderResetSelectedPin,
              icon: const Icon(Icons.lock_reset_rounded),
              label: const Text('Leader PIN reset'),
            ),
          ],
          const SizedBox(height: KuralviSpacing.s16),
          OutlinedButton.icon(
            key: const Key('m01_sakhi_btn'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: () => unawaited(context.push('/sakhi')),
            icon: const Icon(Icons.support_agent_rounded),
            label: Text(
              Localizations.localeOf(context).languageCode == 'ta'
                  ? 'ஒருவருக்கு உதவு (டிஜிட்டல் சகி)'
                  : 'Help someone (Digital Sakhi)',
            ),
          ),
        ],
      ),
    );
  }
}

class _AvatarTile extends StatelessWidget {
  const _AvatarTile({
    required this.id,
    required this.name,
    required this.roleLabel,
    required this.selected,
    required this.onTap,
  });

  final String id;
  final String name;
  final String roleLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$name ($roleLabel)',
      child: InkWell(
        key: ValueKey<String>('m01_tile_$id'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(KuralviSpacing.radiusCard),
        child: Container(
          constraints: const BoxConstraints(minWidth: 96, minHeight: 96),
          padding: const EdgeInsets.all(KuralviSpacing.s12),
          decoration: BoxDecoration(
            color: selected ? KuralviColors.primary50 : KuralviColors.surface,
            borderRadius: BorderRadius.circular(KuralviSpacing.radiusCard),
            border: Border.all(
              color: selected ? KuralviColors.primary500 : KuralviColors.border,
              width: selected ? 2.5 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MemberAvatar(name: name),
              const SizedBox(height: KuralviSpacing.s4),
              Text(name, style: KuralviTypography.body),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(KuralviSpacing.radiusCard),
        child: Container(
          constraints: const BoxConstraints(minWidth: 96, minHeight: 96),
          padding: const EdgeInsets.all(KuralviSpacing.s12),
          decoration: BoxDecoration(
            color: KuralviColors.surface,
            borderRadius: BorderRadius.circular(KuralviSpacing.radiusCard),
            border: Border.all(color: KuralviColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircleAvatar(
                radius: 22,
                backgroundColor: KuralviColors.accent100,
                child: Icon(Icons.add_rounded, color: KuralviColors.warning500),
              ),
              const SizedBox(height: KuralviSpacing.s4),
              Text(label, style: KuralviTypography.body),
            ],
          ),
        ),
      ),
    );
  }
}
