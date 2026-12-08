import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Transcript prefix on progress saved through the missed-call line, so the
/// audit trail shows it came from the (simulated) phone keypad.
const String kIvrTranscriptTag = '[Simulated IVR]';

enum _IvrStage { pick, script, entering, confirm, saved }

/// What the call back reads out for one member. Stored figures only.
@immutable
final class _IvrInfo {
  const _IvrInfo({
    required this.member,
    required this.order,
    required this.line,
    required this.dueRupees,
  });

  final Member member;
  final Order? order;
  final Allocation? line;
  final int dueRupees;
}

/// Simulated missed-call IVR: a member with a basic phone gives a missed
/// call, the system calls back, reads her work and money, and she reports
/// today's work on the keypad. No real call is made.
class SimulatedIvrScreen extends ConsumerStatefulWidget {
  const SimulatedIvrScreen({super.key});

  @override
  ConsumerState<SimulatedIvrScreen> createState() => _SimulatedIvrScreenState();
}

class _SimulatedIvrScreenState extends ConsumerState<SimulatedIvrScreen> {
  List<Member> _members = const <Member>[];
  String? _selectedId;
  _IvrStage _stage = _IvrStage.pick;
  _IvrInfo? _info;
  String _digits = '';
  String _lastLine = '';
  bool _busy = false;

  bool get _isTa => ref.read(localeProvider).languageCode == 'ta';

  @override
  void initState() {
    super.initState();
    unawaited(_loadMembers());
  }

  Future<void> _loadMembers() async {
    try {
      final all = await ref.read(kuralviRepositoryProvider).getMembers();
      if (!mounted) return;
      final me = ref.read(activeProfileProvider).id;
      final members = all
          .where((m) => m.role == MemberRole.member)
          .toList(growable: false);
      setState(() {
        _members = members;
        _selectedId = members.any((m) => m.id == me)
            ? me
            : members.firstOrNull?.id;
      });
    } on Object catch (_) {
      _say(_isTa ? 'பட்டியலை ஏற்ற முடியவில்லை.' : "Couldn't load members.");
    }
  }

  void _say(String text) {
    if (!mounted) return;
    setState(() => _lastLine = text);
    unawaited(speakUiSummary(ref, text));
  }

  Future<void> _giveMissedCall() async {
    final id = _selectedId;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    try {
      final info = await _loadInfo(id);
      if (!mounted) return;
      setState(() {
        _info = info;
        _stage = _IvrStage.script;
        _busy = false;
      });
      _say(_script(info));
    } on Object catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(_isTa ? 'அழைப்பு இணையவில்லை.' : 'The call did not connect.');
    }
  }

  Future<_IvrInfo> _loadInfo(String memberId) async {
    final repo = ref.read(kuralviRepositoryProvider);
    final member = _members.firstWhere((m) => m.id == memberId);
    final orders = await repo.getOrders(status: KuralviOrderStatus.active);
    Order? order;
    Allocation? line;
    for (final o in orders) {
      final l = o.allocations.where((a) => a.memberId == memberId).firstOrNull;
      if (l != null && l.remaining > 0) {
        order = o;
        line = l;
        break;
      }
    }
    final payments = await repo.getPayments(memberId: memberId);
    final due = payments
        .where((p) => p.status == PaymentStatus.due)
        .fold<int>(0, (s, p) => s + p.amount);
    return _IvrInfo(member: member, order: order, line: line, dueRupees: due);
  }

  String _script(_IvrInfo info) {
    final first = info.member.name.split(' ').first;
    final order = info.order;
    final line = info.line;
    final money = spokenRupees(info.dueRupees, isTa: _isTa);
    if (_isTa) {
      final work = order == null || line == null
          ? 'இப்போது உங்களுக்கு வேலை இல்லை. '
          : '${order.productTa}: ${line.assigned} இல் ${line.completed} '
                'முடிந்தது. ${line.remaining} மீதம். ';
      final press1 = order == null ? '' : 'இன்றைய வேலை சொல்ல 1 அழுத்தவும். ';
      return 'வணக்கம் $first. குரல்வி திரும்ப அழைக்கிறது. $work'
          'உங்களுக்கு வர வேண்டியது $money. $press1'
          'மீண்டும் கேட்க 2. முடிக்க 0.';
    }
    final work = order == null || line == null
        ? 'You have no work right now. '
        : '${order.product}: ${line.completed} of ${line.assigned} '
              '${order.unit} done. ${line.remaining} left. ';
    final press1 = order == null ? '' : "Press 1 to tell today's work. ";
    return 'Vanakkam $first. Kuralvi calling you back. $work'
        'Money waiting for you: $money. $press1'
        'Press 2 to hear again. Press 0 to end.';
  }

  void _onKey(String key) {
    switch (_stage) {
      case _IvrStage.script:
        _onScriptKey(key);
      case _IvrStage.entering:
        _onEntryKey(key);
      case _IvrStage.confirm:
        _onConfirmKey(key);
      case _IvrStage.pick:
      case _IvrStage.saved:
        break;
    }
  }

  void _onScriptKey(String key) {
    final info = _info!;
    final order = info.order;
    if (key == '1' && order != null) {
      setState(() {
        _stage = _IvrStage.entering;
        _digits = '';
      });
      _say(
        _isTa
            ? 'எத்தனை ${order.unit} முடித்தீர்கள்? '
                  'எண்ணை அழுத்தி, பிறகு # அழுத்தவும்.'
            : 'How many ${order.unit} did you finish today? '
                  'Type the number, then press hash.',
      );
    } else if (key == '2') {
      _say(_script(info));
    } else if (key == '0') {
      _hangUp();
    }
  }

  void _onEntryKey(String key) {
    if (key == 'star') {
      setState(() => _digits = '');
      return;
    }
    if (key != 'hash') {
      if (_digits.length < 4) setState(() => _digits += key);
      return;
    }
    _checkEntry();
  }

  void _checkEntry() {
    final units = int.tryParse(_digits) ?? 0;
    final line = _info!.line!;
    final unit = _info!.order!.unit;
    if (units <= 0) {
      _say(_isTa ? 'முதலில் எண்ணை அழுத்தவும்.' : 'Please type a number first.');
      return;
    }
    if (units > line.remaining) {
      setState(() => _digits = '');
      _say(
        _isTa
            ? '$units, மீதமுள்ள ${line.remaining} ஐ விட அதிகம். '
                  'மீண்டும் அழுத்தவும்.'
            : '$units is more than the ${line.remaining} $unit left. '
                  'Please type again.',
      );
      return;
    }
    setState(() => _stage = _IvrStage.confirm);
    _say(
      _isTa
          ? 'நீங்கள் $units $unit அழுத்தினீர்கள். சேமிக்க 1. மாற்ற 2.'
          : 'You typed $units $unit. Press 1 to save. Press 2 to change.',
    );
  }

  void _onConfirmKey(String key) {
    if (key == '1') {
      unawaited(_save());
    } else if (key == '2') {
      setState(() {
        _stage = _IvrStage.entering;
        _digits = '';
      });
      _say(_isTa ? 'மீண்டும் அழுத்தவும்.' : 'Type the number again.');
    }
  }

  Future<void> _save() async {
    final info = _info!;
    final order = info.order!;
    final units = int.parse(_digits);
    setState(() => _busy = true);
    try {
      await ref
          .read(kuralviRepositoryProvider)
          .addProgress(
            order.id,
            info.member.id,
            units,
            '$kIvrTranscriptTag keypad: $units ${order.unit}',
          );
      ref.read(dataRevisionProvider.notifier).state += 1;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _stage = _IvrStage.saved;
      });
      _say(_isTa ? 'சேமிக்கப்பட்டது. நன்றி.' : 'Saved. Thank you.');
    } on Object catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(_isTa ? 'சேமிக்க முடியவில்லை.' : 'Could not save. Try again.');
    }
  }

  void _hangUp() {
    setState(() {
      _stage = _IvrStage.pick;
      _info = null;
      _digits = '';
    });
    _say(_isTa ? 'அழைப்பு முடிந்தது.' : 'Call ended.');
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    return KuralviPageScaffold(
      title: isTa ? 'மிஸ்டு கால் வரி (மாதிரி)' : 'Missed-call line (Simulated)',
      spokenSummary: isTa
          ? 'மாதிரி மிஸ்டு கால் வரி. உண்மை அழைப்பு இல்லை.'
          : 'Simulated missed-call line. No real call is made.',
      body: ListView(
        padding: kuralviScreenPadding(context),
        children: [
          _SimulatedNote(isTa: isTa),
          const SizedBox(height: KuralviSpacing.s12),
          if (_stage == _IvrStage.pick)
            ..._pickStep(isTa: isTa)
          else
            ..._callStep(isTa: isTa),
        ],
      ),
    );
  }

  List<Widget> _pickStep({required bool isTa}) => [
    Text(
      isTa
          ? 'யார் மிஸ்டு கால் கொடுக்கிறார்?'
          : 'Who is giving the missed call?',
      style: KuralviTypography.subtitle,
    ),
    const SizedBox(height: KuralviSpacing.s8),
    Wrap(
      spacing: KuralviSpacing.s8,
      runSpacing: KuralviSpacing.s8,
      children: [
        for (final m in _members)
          ChoiceChip(
            key: Key('ivr_member_${m.id}'),
            label: Text(m.name),
            selected: _selectedId == m.id,
            onSelected: (_) => setState(() => _selectedId = m.id),
          ),
      ],
    ),
    const SizedBox(height: KuralviSpacing.s16),
    FilledButton.icon(
      key: const Key('ivr_missed_call_btn'),
      style: FilledButton.styleFrom(minimumSize: const Size(0, 64)),
      onPressed: _selectedId == null || _busy
          ? null
          : () => unawaited(_giveMissedCall()),
      icon: const Icon(Icons.phone_missed_rounded, size: 28),
      label: Text(isTa ? 'மிஸ்டு கால் கொடு' : 'Give missed call'),
    ),
  ];

  List<Widget> _callStep({required bool isTa}) => [
    _CallCard(
      line: _lastLine,
      digits: _stage == _IvrStage.entering ? _digits : null,
      isTa: isTa,
    ),
    const SizedBox(height: KuralviSpacing.s12),
    if (_stage == _IvrStage.saved) ...[
      Row(
        key: const Key('ivr_saved'),
        children: [
          const Icon(Icons.check_circle_rounded, color: KuralviColors.primary),
          const SizedBox(width: KuralviSpacing.s8),
          Text(
            isTa ? 'சேமிக்கப்பட்டது' : 'Saved',
            style: KuralviTypography.subtitle,
          ),
        ],
      ),
      const SizedBox(height: KuralviSpacing.s12),
      OutlinedButton(
        key: const Key('ivr_done_btn'),
        onPressed: _hangUp,
        child: Text(isTa ? 'அழைப்பை முடி' : 'End call'),
      ),
    ] else ...[
      _Keypad(onKey: _busy ? null : _onKey),
      const SizedBox(height: KuralviSpacing.s8),
      TextButton.icon(
        key: const Key('ivr_hangup'),
        onPressed: _hangUp,
        icon: const Icon(Icons.call_end_rounded, color: KuralviColors.danger),
        label: Text(isTa ? 'துண்டி' : 'Hang up'),
      ),
    ],
  ];
}

class _CallCard extends StatelessWidget {
  const _CallCard({
    required this.line,
    required this.digits,
    required this.isTa,
  });

  final String line;
  final String? digits;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    final typed = digits;
    return Material(
      color: KuralviColors.primary50,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(KuralviSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.phone_in_talk_rounded),
                const SizedBox(width: KuralviSpacing.s8),
                Text(
                  isTa ? 'திரும்ப அழைப்பு' : 'Call back',
                  style: KuralviTypography.label,
                ),
              ],
            ),
            const SizedBox(height: KuralviSpacing.s8),
            Text(
              line,
              key: const Key('ivr_script'),
              style: KuralviTypography.body,
            ),
            if (typed != null) ...[
              const SizedBox(height: KuralviSpacing.s8),
              Text(
                typed.isEmpty ? '_' : typed,
                key: const Key('ivr_entry'),
                style: KuralviTypography.title,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SimulatedNote extends StatelessWidget {
  const _SimulatedNote({required this.isTa});

  final bool isTa;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('ivr_simulated_label'),
      padding: const EdgeInsets.all(KuralviSpacing.s12),
      decoration: BoxDecoration(
        color: KuralviColors.cautionContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: KuralviColors.cautionBorder),
      ),
      child: Text(
        isTa
            ? 'Simulated (மாதிரி): உண்மை அழைப்பு செய்யப்படாது. '
                  'சாதாரண போன் உள்ளவர்கள் மிஸ்டு கால் மூலம் வேலை சொல்லும் வழி.'
            : 'Simulated: no real call is made. This shows how a member with '
                  'a basic phone reports work by missed call and keypad.',
        style: KuralviTypography.caption,
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey});

  final void Function(String key)? onKey;

  static const List<(String, String)> _keys = [
    ('1', '1'),
    ('2', '2'),
    ('3', '3'),
    ('4', '4'),
    ('5', '5'),
    ('6', '6'),
    ('7', '7'),
    ('8', '8'),
    ('9', '9'),
    ('star', '*'),
    ('0', '0'),
    ('hash', '#'),
  ];

  @override
  Widget build(BuildContext context) {
    final press = onKey;
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: KuralviSpacing.s8,
      crossAxisSpacing: KuralviSpacing.s8,
      childAspectRatio: 1.8,
      children: [
        for (final (id, label) in _keys)
          FilledButton.tonal(
            key: Key('ivr_key_$id'),
            onPressed: press == null ? null : () => press(id),
            child: Text(label, style: const TextStyle(fontSize: 24)),
          ),
      ],
    );
  }
}
