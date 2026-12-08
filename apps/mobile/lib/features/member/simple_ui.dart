import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:kuralvi_mobile/core/voice/nlu/grammar.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

/// Low-literacy building blocks: money as rupee-note pictures, progress as
/// bag pictures, and a green / yellow / red work light. Pure helpers sit at
/// the top so they can be unit-tested; widgets follow.
///
/// All money here is whole rupees for display only. Domain maths stays in
/// integer paise in `kuralvi_domain`; nothing here computes a payout.

// ---------------------------------------------------------------------------
// Rupee notes
// ---------------------------------------------------------------------------

/// Indian notes and coins in common use, largest first.
const List<int> kRupeeDenominations = <int>[500, 200, 100, 50, 20, 10, 5, 2, 1];

/// Splits [rupees] into the fewest notes/coins, largest first.
List<({int value, int count})> breakIntoNotes(int rupees) {
  if (rupees <= 0) return const <({int value, int count})>[];
  var rest = rupees;
  final out = <({int value, int count})>[];
  for (final d in kRupeeDenominations) {
    final c = rest ~/ d;
    if (c > 0) {
      out.add((value: d, count: c));
      rest -= c * d;
    }
  }
  return List.unmodifiable(out);
}

/// Real colour family of each note, so members can match what they hold.
Color noteColour(int value) => switch (value) {
  500 => KuralviColors.note500,
  200 => KuralviColors.note200,
  100 => KuralviColors.note100,
  50 => KuralviColors.note50,
  20 => KuralviColors.note20,
  10 => KuralviColors.note10,
  _ => KuralviColors.noteCoin,
};

bool isCoin(int value) => value <= 5;

// ---------------------------------------------------------------------------
// Spoken amounts (Indian numbering: thousand, lakh, crore)
// ---------------------------------------------------------------------------

const List<String> _ones = <String>[
  'zero',
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
  'thirteen',
  'fourteen',
  'fifteen',
  'sixteen',
  'seventeen',
  'eighteen',
  'nineteen',
];

const List<String> _tens = <String>[
  '',
  '',
  'twenty',
  'thirty',
  'forty',
  'fifty',
  'sixty',
  'seventy',
  'eighty',
  'ninety',
];

String _belowHundred(int n) {
  if (n < 20) return _ones[n];
  final t = _tens[n ~/ 10];
  final o = n % 10;
  return o == 0 ? t : '$t ${_ones[o]}';
}

String _belowThousand(int n) {
  final h = n ~/ 100;
  final r = n % 100;
  final parts = <String>[
    if (h > 0) '${_ones[h]} hundred',
    if (r > 0) _belowHundred(r),
  ];
  return parts.join(' ');
}

/// Indian-system words for a whole number ("one lakh twenty thousand").
String indianNumberWords(int n) {
  if (n == 0) return 'zero';
  var rest = n.abs();
  final crore = rest ~/ 10000000;
  rest %= 10000000;
  final lakh = rest ~/ 100000;
  rest %= 100000;
  final thousand = rest ~/ 1000;
  rest %= 1000;
  final parts = <String>[
    if (crore > 0) '${indianNumberWords(crore)} crore',
    if (lakh > 0) '${_belowHundred(lakh)} lakh',
    if (thousand > 0) '${_belowHundred(thousand)} thousand',
    if (rest > 0) _belowThousand(rest),
  ];
  final words = parts.join(' ');
  return n < 0 ? 'minus $words' : words;
}

/// Spoken English amount the way rural members count: lakh, never million.
String spokenRupeesIndianEn(int rupees) {
  final unit = rupees.abs() == 1 ? 'rupee' : 'rupees';
  return '${indianNumberWords(rupees)} $unit';
}

// ---------------------------------------------------------------------------
// Work light and bag pictures
// ---------------------------------------------------------------------------

enum WorkLight { green, yellow, red }

/// Green = fine, yellow = deadline close, red = behind. Display only.
WorkLight workLightFor({
  required int assigned,
  required int completed,
  required int daysLeft,
  int? usualPerDay,
  bool isBehind = false,
}) {
  final remaining = math.max(0, assigned - completed);
  if (remaining == 0) return WorkLight.green;
  if (isBehind) return WorkLight.red;
  if (usualPerDay != null &&
      usualPerDay > 0 &&
      remaining > usualPerDay * math.max(1, daysLeft)) {
    return WorkLight.red;
  }
  if (daysLeft <= 2) return WorkLight.yellow;
  return WorkLight.green;
}

/// Units represented by one bag icon so a row never exceeds [maxIcons].
int bagIconScale({required int total, int maxIcons = 20}) {
  if (total <= maxIcons) return 1;
  return (total / maxIcons).ceil();
}

// ---------------------------------------------------------------------------
// Bulk approve with exceptions
// ---------------------------------------------------------------------------

typedef DuePayout = ({String id, String memberId, int amount});
typedef PaidAmount = ({String memberId, int amount});

/// Splits due payouts into the ones safe to approve together and the ones a
/// human should open one by one (over 3x the member's own average). Members
/// with no history are never flagged: there is nothing to compare against.
({List<DuePayout> normal, List<DuePayout> flagged})
splitNormalAndFlaggedPayouts({
  required List<DuePayout> due,
  required List<PaidAmount> paidHistory,
  int multiplier = 3,
}) {
  final sums = <String, int>{};
  final counts = <String, int>{};
  for (final p in paidHistory) {
    sums[p.memberId] = (sums[p.memberId] ?? 0) + p.amount;
    counts[p.memberId] = (counts[p.memberId] ?? 0) + 1;
  }
  final normal = <DuePayout>[];
  final flagged = <DuePayout>[];
  for (final d in due) {
    final n = counts[d.memberId] ?? 0;
    // Integer compare: amount * n > multiplier * sum  <=>  amount > 3 x avg.
    final isUnusual = n > 0 && d.amount * n > multiplier * sums[d.memberId]!;
    (isUnusual ? flagged : normal).add(d);
  }
  return (
    normal: List.unmodifiable(normal),
    flagged: List.unmodifiable(flagged),
  );
}

// ---------------------------------------------------------------------------
// Voice routing for members
// ---------------------------------------------------------------------------

/// Where a member's spoken question should take her, or null to stay.
String? memberVoiceRouteFor(VoiceIntent intent) => switch (intent) {
  VoiceIntent.askEarnings => '/m/earnings?speak=1',
  VoiceIntent.askWhy => '/m/earnings?why=1',
  VoiceIntent.askStatus => '/m/work',
  VoiceIntent.reportProgress => '/m/work/report',
  VoiceIntent.dispute => '/m/earnings',
  _ => null,
};

// ---------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------

/// Money as coloured note pictures, grouped by value with a "× n" badge.
class RupeeNotesView extends StatelessWidget {
  const RupeeNotesView({required this.rupees, this.noteWidth = 56, super.key});

  final int rupees;
  final double noteWidth;

  @override
  Widget build(BuildContext context) {
    final notes = breakIntoNotes(rupees);
    if (notes.isEmpty) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: Wrap(
        key: const Key('rupee_notes_view'),
        alignment: WrapAlignment.center,
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final n in notes)
            _NoteStack(value: n.value, count: n.count, width: noteWidth),
        ],
      ),
    );
  }
}

class _NoteStack extends StatelessWidget {
  const _NoteStack({
    required this.value,
    required this.count,
    required this.width,
  });

  final int value;
  final int count;
  final double width;

  @override
  Widget build(BuildContext context) {
    final coin = isCoin(value);
    final h = coin ? width * 0.6 : width * 0.5;
    final w = coin ? width * 0.6 : width;
    final face = Container(
      width: w,
      height: h,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: noteColour(value),
        shape: coin ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: coin ? null : BorderRadius.circular(4),
        // A dark border helps users who read notes by colour (MicroSave).
        border: Border.all(color: KuralviColors.noteInk, width: 1.2),
      ),
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Text(
            '₹$value',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: KuralviColors.noteInk,
            ),
          ),
        ),
      ),
    );
    return Row(
      key: Key('rupee_note_$value'),
      mainAxisSize: MainAxisSize.min,
      children: [
        face,
        if (count > 1) ...[
          const SizedBox(width: 2),
          Text(
            '×$count',
            style: KuralviTypography.label.copyWith(
              fontWeight: FontWeight.w800,
              color: KuralviColors.textPrimary,
            ),
          ),
        ],
      ],
    );
  }
}

/// Progress as bag pictures: filled bags = done, outlined = still to make.
class BagProgressView extends StatelessWidget {
  const BagProgressView({
    required this.done,
    required this.total,
    this.maxIcons = 20,
    this.iconSize = 20,
    this.isTa = false,
    super.key,
  });

  final int done;
  final int total;
  final int maxIcons;
  final double iconSize;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    if (total <= 0) return const SizedBox.shrink();
    final per = bagIconScale(total: total, maxIcons: maxIcons);
    final slots = (total / per).ceil();
    final filled = math.min(slots, (math.min(done, total) / per).floor());
    return Column(
      key: const Key('bag_progress_view'),

      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 2,
            runSpacing: 2,
            children: [
              for (var i = 0; i < slots; i++)
                Icon(
                  i < filled
                      ? Icons.shopping_bag_rounded
                      : Icons.shopping_bag_outlined,
                  size: iconSize,
                  color: i < filled
                      ? KuralviColors.success
                      : KuralviColors.bagEmpty,
                ),
            ],
          ),
        ),
        if (per > 1)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              isTa ? '1 படம் = $per' : '1 picture = $per',
              style: KuralviTypography.caption.copyWith(
                color: KuralviColors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}

/// Traffic-light dot with a short word; the colour alone carries meaning.
class WorkLightBadge extends StatelessWidget {
  const WorkLightBadge({required this.light, required this.isTa, super.key});

  final WorkLight light;
  final bool isTa;

  static Color colourOf(WorkLight l) => switch (l) {
    WorkLight.green => KuralviColors.lightGreen,
    WorkLight.yellow => KuralviColors.lightYellow,
    WorkLight.red => KuralviColors.lightRed,
  };

  static String wordOf(WorkLight l, {required bool isTa}) => switch (l) {
    WorkLight.green => isTa ? 'சரியாக உள்ளது' : 'On track',
    WorkLight.yellow => isTa ? 'நேரம் குறைவு' : 'Time is short',
    WorkLight.red => isTa ? 'உதவி வேண்டுமா?' : 'Need help?',
  };

  @override
  Widget build(BuildContext context) {
    final c = colourOf(light);
    return Semantics(
      label: wordOf(light, isTa: isTa),
      excludeSemantics: true,
      child: Row(
        key: Key('work_light_${light.name}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: KuralviColors.surface, width: 2),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              wordOf(light, isTa: isTa),
              style: KuralviTypography.label.copyWith(
                color: c,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
