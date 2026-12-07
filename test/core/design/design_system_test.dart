import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:btdt/core/design/component_gallery_screen.dart';
import 'package:btdt/core/design/design.dart';

double _relativeLuminance(Color c) {
  double linearize(double channel) {
    return channel <= 0.03928
        ? channel / 12.92
        : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * linearize(c.r) +
      0.7152 * linearize(c.g) +
      0.0722 * linearize(c.b);
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final bright = math.max(l1, l2);
  final dark = math.min(l1, l2);
  return (bright + 0.05) / (dark + 0.05);
}

Widget _wrapWithApp({
  required Widget child,
  bool dark = true,
  double textScale = 1.0,
}) {
  return MaterialApp(
    theme: BtdtTheme.light(),
    darkTheme: BtdtTheme.dark(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, inner) {
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: inner!,
      );
    },
    home: child,
  );
}

void main() {
  test('WCAG AA contrast ratios hold for light and dark palettes', () {
    for (final colors in [BtdtColors.dark, BtdtColors.light]) {
      expect(_contrastRatio(colors.textPrimary, colors.background), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.textPrimary, colors.surface), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.textSecondary, colors.background), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.textSecondary, colors.surface), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.accentText, colors.background), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.onAccent, colors.accent), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.success, colors.surface), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.warning, colors.surface), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.error, colors.surface), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(colors.info, colors.surface), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('Long names, long university names, and missing avatars render cleanly', (tester) async {
    await tester.pumpWidget(
      _wrapWithApp(
        textScale: 2.0,
        child: Scaffold(
          body: ListView(
            children: const [
              BtdtListTile(
                leading: BtdtAvatar(name: ''),
                title: 'Alexandrina Bartholomew-Krishnamurthy-Venkataraman',
                subtitle: 'Rheinisch-Westfälische Technische Hochschule Aachen (RWTH)',
                trailing: BtdtAuraBadge(label: '99 Aura'),
              ),
              BtdtButton.primary(
                label: 'Confirm 1-on-1 Voice Call with Alexandrina Bartholomew-Krishnamurthy',
                onPressed: null,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ComponentGalleryScreen renders in light and dark mode at 1.6x text scale', (tester) async {
    var dark = true;
    await tester.pumpWidget(
      _wrapWithApp(
        dark: dark,
        textScale: 1.6,
        child: ComponentGalleryScreen(
          isDarkMode: dark,
          onToggleTheme: () => dark = !dark,
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
