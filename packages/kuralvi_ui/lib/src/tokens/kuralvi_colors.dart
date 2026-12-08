import 'package:flutter/material.dart';

/// All Kuralvi colour tokens (design v2).
/// This is the ONLY file permitted to contain raw colour literals.
///
/// Every text/background pair below is >= 4.5:1:
///   white on forest 7.7 · forest on leaf 6.7 · ink on white 16.3 ·
///   ink-soft on white/paper > 5 · ink on turmeric 8.0 ·
///   turmeric-text on warnContainer 4.7 · kumkum on white 6.5 ·
///   paid-green on white 5.3.
abstract final class KuralviColors {
  // Core brand palette
  static const Color primary = Color(0xFF0F5E4B); // forest
  static const Color primaryDark = Color(0xFF0A4537);
  static const Color primaryLight = Color(0xFFE3F2EC); // leaf
  static const Color accent = Color(0xFFF2A31B); // turmeric: FILL only
  static const Color accentLight = Color(0xFFFFF4E2); // warnContainer
  static const Color danger = Color(0xFFB3261E); // kumkum
  static const Color success = Color(0xFF1E7A47); // paid-green
  static const Color background = Color(0xFFF6F7F4); // paper
  static const Color surface = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF14231D); // ink
  static const Color textSecondary = Color(0xFF4A5A53); // ink-soft
  static const Color border = Color(0xFFE1E6E2); // hairline
  static const Color outline = Color(0xFFC5CEC8);

  // Tints (surfaces only, never behind icons)
  static const Color tintMint = Color(0xFFE3F2EC);
  static const Color tintSky = Color(0xFFE4F0F7);
  static const Color tintPeach = Color(0xFFFCE8E6); // errorContainer
  static const Color tintSand = Color(0xFFF7F2E8);
  static const Color tintLilac = Color(0xFFEFEBF8);

  /// Avatar pairs: (background tint, initials colour). All >= 4.5:1.
  static const List<(Color, Color)> avatarPairs = [
    (Color(0xFFDDF1E4), Color(0xFF0B5D3B)),
    (Color(0xFFDCEFF8), Color(0xFF0B4F6C)),
    (Color(0xFFFBE3D6), Color(0xFF7A2E0E)),
    (Color(0xFFEDE3F7), Color(0xFF5A2D82)),
    (Color(0xFFF9DDE8), Color(0xFF7A1F45)),
    (Color(0xFFF7EBC8), Color(0xFF6B4E00)),
    (Color(0xFFE0F2F1), Color(0xFF00534B)),
    (Color(0xFFE8EAF6), Color(0xFF283593)),
  ];

  /// Background tints of [avatarPairs] (kept for compatibility).
  static const List<Color> avatarPalette = [
    Color(0xFFDDF1E4),
    Color(0xFFDCEFF8),
    Color(0xFFFBE3D6),
    Color(0xFFEDE3F7),
    Color(0xFFF9DDE8),
    Color(0xFFF7EBC8),
    Color(0xFFE0F2F1),
    Color(0xFFE8EAF6),
  ];

  static int _avatarIndex(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 0;
    var hash = 0;
    for (final unit in trimmed.codeUnits) {
      hash = ((hash << 5) - hash + unit) & 0x7FFFFFFF;
    }
    return hash % avatarPairs.length;
  }

  /// Deterministic avatar background tint for [name].
  static Color avatarColorFor(String name) =>
      avatarPairs[_avatarIndex(name)].$1;

  /// Deterministic dark initials colour that pairs with [avatarColorFor].
  static Color avatarInkFor(String name) => avatarPairs[_avatarIndex(name)].$2;

  // Derived semantic & compatibility aliases
  static const Color bg = background;
  static const Color surfaceRaised = surface;
  static const Color onPrimary = surface;
  static const Color transparent = Color(0x00000000);
  static const Color overlay = Color.fromRGBO(20, 35, 29, 0.55);
  static const Color onPrimaryMuted = Color.fromRGBO(255, 255, 255, 0.22);
  static const Color onPrimarySoft = Color.fromRGBO(255, 255, 255, 0.85);

  static const Color primary50 = primaryLight;
  static const Color primary100 = primaryLight;
  static const Color primary200 = primaryLight;
  static const Color primary300 = primary;
  static const Color primary400 = primary;
  static const Color primary500 = primary;
  static const Color primary600 = primaryDark;
  static const Color primary700 = primaryDark;
  static const Color primary800 = primaryDark;
  static const Color primary900 = primaryDark;
  static const Color primaryGradientEnd = primary;
  static const Color focus = primary;

  static const Color accent500 = accent;
  static const Color accent100 = accentLight;

  static const Color textDisabled = textSecondary;

  // Status
  static const Color success500 = success;
  static const Color success100 = tintMint;
  static const Color warning500 = Color(0xFF8A6A00); // turmeric-text
  static const Color warning100 = accentLight;
  static const Color danger500 = danger;
  static const Color danger100 = tintPeach;
  static const Color info500 = primaryDark;
  static const Color info100 = tintSky;

  // Money emphasis. `moneyDue` is only for money the leader still owes.
  static const Color moneyDue = danger;
  static const Color moneyPaid = success;

  // Shadows (level1 hero card only)
  static const Color cardShadowColor = Color.fromRGBO(20, 35, 29, 0.08);
  static const Color sheetShadowColor = Color.fromRGBO(20, 35, 29, 0.12);

  /// Soft forest glow, used ONLY behind the live mic.
  static const Color micGlow = Color.fromRGBO(15, 94, 75, 0.28);

  /// Flat on purpose: design v2 has no gradients. Kept as a const so older
  /// call sites keep compiling; both stops are the same colour.
  static const LinearGradient headerGradient = LinearGradient(
    colors: [primary, primary],
  );

  static const LinearGradient gradientEarn = headerGradient;

  // Low-literacy aids (member app). Rupee notes use the real note colour
  // families so members can match the picture to the money they hold.
  static const Color note500 = Color(0xFF9A978C); // stone grey
  static const Color note200 = Color(0xFFF2B630); // bright yellow
  static const Color note100 = Color(0xFFA996D6); // lavender
  static const Color note50 = Color(0xFF4DB8D8); // fluorescent blue
  static const Color note20 = Color(0xFFBFCB3E); // greenish yellow
  static const Color note10 = Color(0xFF8B5A3C); // chocolate brown
  static const Color noteCoin = Color(0xFFC9C9C9); // silver
  static const Color noteInk = Color(0xFF1E1E1E);
  static const Color bagEmpty = Color(0xFFB7C7BE);

  /// Traffic-light work status (always shown with an icon and a word).
  static const Color lightGreen = Color(0xFF1E9E4A);
  static const Color lightYellow = Color(0xFFB7800A);
  static const Color lightRed = Color(0xFFD93025);

  /// Digital Sakhi assisted-mode banner: ink on sand, >= 4.5:1.
  static const Color assistContainer = Color(0xFFFFE8C7);
  static const Color assistIcon = Color(0xFF8A4B00);
  static const Color assistText = Color(0xFF5C3200);

  /// "Check first" / simulated notices.
  static const Color cautionContainer = Color(0xFFFFF7EA);
  static const Color cautionBorder = Color(0xFFF3DFC1);
}
