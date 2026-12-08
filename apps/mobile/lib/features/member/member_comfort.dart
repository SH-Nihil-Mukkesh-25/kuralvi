import 'package:flutter/material.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';
import 'package:kuralvi_ui/kuralvi_ui.dart';

export 'package:kuralvi_mobile/widgets/leader_ui_chrome.dart'
    show KuralviCollectiveMark;

/// Member-side pastel card tokens matching the simplified member aesthetic.
const Color memberMintBg = Color(0xFFEAF7EC);
const Color memberMintAccent = Color(0xFF1E7A47);
const Color memberBlushBg = Color(0xFFFDECE8);
const Color memberBlushAccent = Color(0xFF9B2C20);
const Color memberCreamBg = Color(0xFFFFF3E2);
const Color memberCreamAccent = Color(0xFFD98A16);
const Color memberLavenderBg = Color(0xFFEFEAFF);
const Color memberLavenderAccent = Color(0xFF4A6CF7);
const Color memberUnreadDot = Color(0xFFE53935);

/// Layered rolling green hills fallback used if the raster footer illustration
/// is unavailable in a test or asset bundle.
class MemberHillsFallback extends CustomPainter {
  const MemberHillsFallback();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final sage = Paint()..color = const Color(0xFF9BD0A8);
    final backHills = Path()
      ..moveTo(0, h * 0.66)
      ..quadraticBezierTo(w * 0.18, h * 0.44, w * 0.42, h * 0.62)
      ..quadraticBezierTo(w * 0.68, h * 0.36, w * 0.92, h * 0.56)
      ..lineTo(w, h * 0.52)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(backHills, sage);

    final emerald = Paint()..color = const Color(0xFF4F9E6F);
    final midHills = Path()
      ..moveTo(0, h * 0.78)
      ..quadraticBezierTo(w * 0.24, h * 0.58, w * 0.52, h * 0.76)
      ..quadraticBezierTo(w * 0.80, h * 0.52, w, h * 0.72)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(midHills, emerald);

    final forest = Paint()..color = const Color(0xFF146A4D);
    final frontHills = Path()
      ..moveTo(0, h * 0.90)
      ..quadraticBezierTo(w * 0.34, h * 0.74, w * 0.66, h * 0.86)
      ..quadraticBezierTo(w * 0.88, h * 0.76, w, h * 0.84)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(frontHills, forest);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Member comfort typography: never below 14sp, 18sp default body, 1.4 line
/// height for Tamil and English readability.
TextStyle get memberBody18 =>
    KuralviTypography.body.copyWith(fontSize: 18, height: 1.4);

TextStyle get memberBody16 =>
    KuralviTypography.body.copyWith(fontSize: 16, height: 1.4);

TextStyle get memberSecondary14 => KuralviTypography.bodyMd.copyWith(
  fontSize: 14,
  height: 1.4,
  color: KuralviColors.textSecondary,
);

/// Balanced outer padding for member spoke screens inside the 24dp
/// curved white sheet.
EdgeInsets memberScreenPadding(BuildContext context) {
  return EdgeInsets.fromLTRB(
    20,
    20,
    20,
    MediaQuery.paddingOf(context).bottom + 28,
  );
}

/// Indian rupee grouping (e.g. 4200 -> "4,200").
String formatInr(int amount) {
  final sign = amount < 0 ? '-' : '';
  final s = amount.abs().toString();
  if (s.length <= 3) return '$sign$s';
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final groups = <String>[];
  while (rest.length > 2) {
    groups.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) groups.insert(0, rest);
  return '$sign${groups.join(',')},$last3';
}

/// Formats whole-rupee amounts in words for TTS ("4,200 rupees" / Tamil words).
String spokenRupees(int rupees, {required bool isTa}) {
  if (isTa) {
    return speakNumbers(rupees * 100);
  }
  return spokenRupeesIndianEn(rupees);
}

/// Replaces inline `₹4,200` tokens with spoken rupee words before TTS.
String sanitizeRupeesForTts(String text, {required bool isTa}) {
  return text.replaceAllMapped(RegExp(r'₹\s*([0-9][0-9,]*)'), (match) {
    final digits = match.group(1)!.replaceAll(',', '');
    final value = int.tryParse(digits);
    if (value == null) return match.group(0)!;
    return spokenRupees(value, isTa: isTa);
  });
}

/// Wraps icon + button text in [Flexible] so long labels never overflow at
/// 200% font scale on 360dp phones.
Widget memberButtonChild({
  required IconData icon,
  required String label,
  double iconSize = 24,
}) {
  return Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(icon, size: iconSize),
      const SizedBox(width: KuralviSpacing.s8),
      Flexible(child: Text(label, textAlign: TextAlign.center)),
    ],
  );
}

/// Calm full-screen confirmation after saving work or sending a reply:
/// big green check, one sentence, full-width "Done" button returning to Home.
class MemberDoneView extends StatelessWidget {
  const MemberDoneView({
    required this.sentence,
    required this.doneLabel,
    required this.onDone,
    this.doneKey,
    this.buttonKey,
    super.key,
  });

  final String sentence;
  final String doneLabel;
  final VoidCallback onDone;
  final Key? doneKey;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    return Center(
      key: doneKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(KuralviSpacing.s24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(Icons.check_circle_rounded, size: 96, color: status.paidText),
            const SizedBox(height: KuralviSpacing.s24),
            Text(
              sentence,
              textAlign: TextAlign.center,
              style:
                  Theme.of(context).textTheme.titleLarge?.copyWith(
                    height: 1.4,
                    color: KuralviColors.textPrimary,
                  ) ??
                  KuralviTypography.title,
            ),
            const SizedBox(height: KuralviSpacing.s32),
            FilledButton(
              key: buttonKey,
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 64),
                textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
              ),
              onPressed: onDone,
              child: Text(doneLabel),
            ),
          ],
        ),
      ),
    );
  }
}
