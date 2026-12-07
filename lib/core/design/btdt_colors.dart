import 'package:flutter/material.dart';

/// 10-step neutral scale plus recessed well derived from docs/design/web_tokens.css.
abstract final class BtdtNeutrals {
  static const Color n0 = Color(0xFFFFFFFF);
  static const Color n50 = Color(0xFFFAF9F8);
  static const Color n100 = Color(0xFFF2EFF0);
  static const Color n200 = Color(0xFFE3DFE0);
  static const Color n300 = Color(0xFFC7C1C3);
  static const Color n400 = Color(0xFF8C8587);
  static const Color n500 = Color(0xFF6E686A);
  static const Color n600 = Color(0xFF5E585A);
  static const Color n700 = Color(0xFF2C292A);
  static const Color n800 = Color(0xFF1C1C1E);
  static const Color n900 = Color(0xFF141213);
  static const Color wellDark = Color(0xFF0F0E0F);

  /// Single brand accent (Crimzon) from --accent.
  static const Color crimzon = Color(0xFFFF5A2E);
  static const Color crimzonLightText = Color(0xFFC83810);
  static const Color crimzonDarkText = Color(0xFFFF744D);
}

/// Theme-aware color tokens for BTDT light and dark themes.
@immutable
class BtdtColors extends ThemeExtension<BtdtColors> {
  const BtdtColors({
    required this.background,
    required this.surface,
    required this.well,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textDisabled,
    required this.accent,
    required this.accentText,
    required this.accentTint,
    required this.onAccent,
    required this.success,
    required this.warning,
    required this.error,
    required this.info,
    required this.shimmerBase,
    required this.shimmerHighlight,
  });

  final Color background;
  final Color surface;
  final Color well;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textDisabled;
  final Color accent;
  final Color accentText;
  final Color accentTint;
  final Color onAccent;
  final Color success;
  final Color warning;
  final Color error;
  final Color info;
  final Color shimmerBase;
  final Color shimmerHighlight;

  static const BtdtColors dark = BtdtColors(
    background: BtdtNeutrals.n900,
    surface: BtdtNeutrals.n800,
    well: BtdtNeutrals.wellDark,
    border: Color(0x14FFFFFF),
    borderStrong: Color(0x24FFFFFF),
    textPrimary: BtdtNeutrals.n0,
    textSecondary: Color(0xFFA39C9E),
    textMuted: BtdtNeutrals.n400,
    textDisabled: BtdtNeutrals.n500,
    accent: BtdtNeutrals.crimzon,
    accentText: BtdtNeutrals.crimzonDarkText,
    accentTint: Color(0x24FF5A2E),
    onAccent: BtdtNeutrals.n900,
    success: Color(0xFF34C759),
    warning: Color(0xFFFF9F0A),
    error: Color(0xFFFF6961),
    info: Color(0xFF5AC8FA),
    shimmerBase: BtdtNeutrals.n800,
    shimmerHighlight: BtdtNeutrals.n700,
  );

  static const BtdtColors light = BtdtColors(
    background: BtdtNeutrals.n50,
    surface: BtdtNeutrals.n0,
    well: BtdtNeutrals.n100,
    border: BtdtNeutrals.n200,
    borderStrong: BtdtNeutrals.n300,
    textPrimary: BtdtNeutrals.n900,
    textSecondary: BtdtNeutrals.n600,
    textMuted: BtdtNeutrals.n500,
    textDisabled: BtdtNeutrals.n300,
    accent: BtdtNeutrals.crimzon,
    accentText: BtdtNeutrals.crimzonLightText,
    accentTint: Color(0x1FFF5A2E),
    onAccent: BtdtNeutrals.n900,
    success: Color(0xFF147A33),
    warning: Color(0xFF9E5600),
    error: Color(0xFFC9231B),
    info: Color(0xFF0062CC),
    shimmerBase: BtdtNeutrals.n100,
    shimmerHighlight: BtdtNeutrals.n200,
  );

  @override
  BtdtColors copyWith({
    Color? background,
    Color? surface,
    Color? well,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? textDisabled,
    Color? accent,
    Color? accentText,
    Color? accentTint,
    Color? onAccent,
    Color? success,
    Color? warning,
    Color? error,
    Color? info,
    Color? shimmerBase,
    Color? shimmerHighlight,
  }) {
    return BtdtColors(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      well: well ?? this.well,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textDisabled: textDisabled ?? this.textDisabled,
      accent: accent ?? this.accent,
      accentText: accentText ?? this.accentText,
      accentTint: accentTint ?? this.accentTint,
      onAccent: onAccent ?? this.onAccent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      info: info ?? this.info,
      shimmerBase: shimmerBase ?? this.shimmerBase,
      shimmerHighlight: shimmerHighlight ?? this.shimmerHighlight,
    );
  }

  @override
  BtdtColors lerp(ThemeExtension<BtdtColors>? other, double t) {
    if (other is! BtdtColors) return this;
    return BtdtColors(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      well: Color.lerp(well, other.well, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      accentTint: Color.lerp(accentTint, other.accentTint, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
      info: Color.lerp(info, other.info, t)!,
      shimmerBase: Color.lerp(shimmerBase, other.shimmerBase, t)!,
      shimmerHighlight: Color.lerp(shimmerHighlight, other.shimmerHighlight, t)!,
    );
  }
}

extension BtdtColorsContext on BuildContext {
  BtdtColors get btdtColors => Theme.of(this).extension<BtdtColors>() ?? BtdtColors.dark;
}
