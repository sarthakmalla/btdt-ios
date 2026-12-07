import 'package:flutter/material.dart';

import 'btdt_colors.dart';
import 'btdt_spacing.dart';
import 'btdt_typography.dart';

/// Builds light and dark ThemeData with zero Material blue and zero stacked shadows.
abstract final class BtdtTheme {
  static ThemeData light() => _build(BtdtColors.light, Brightness.light);

  static ThemeData dark() => _build(BtdtColors.dark, Brightness.dark);

  static ThemeData _build(BtdtColors colors, Brightness brightness) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: colors.onAccent,
      secondary: colors.accent,
      onSecondary: colors.onAccent,
      error: colors.error,
      onError: BtdtNeutrals.n0,
      surface: colors.surface,
      onSurface: colors.textPrimary,
      onSurfaceVariant: colors.textSecondary,
      outline: colors.border,
      outlineVariant: colors.borderStrong,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: BtdtTypography.fontFamily,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.background,
      textTheme: BtdtTypography.textTheme(colors.textPrimary, colors.textSecondary),
      dividerColor: colors.border,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.background,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: BtdtTypography.titleMedium.copyWith(color: colors.textPrimary),
      ),
      cardTheme: CardThemeData(
        color: colors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BtdtRadii.lg),
          side: BorderSide(color: colors.border, width: BtdtSpacing.borderThin),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.surface,
        contentTextStyle: BtdtTypography.bodyMedium.copyWith(color: colors.textPrimary),
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BtdtRadii.md),
          side: BorderSide(color: colors.borderStrong, width: BtdtSpacing.borderThin),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[colors],
    );
  }
}
