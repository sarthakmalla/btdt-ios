import 'package:flutter/animation.dart';

/// 4pt spacing grid and border widths.
abstract final class BtdtSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;

  static const double borderThin = 1.0;
  static const double borderFocus = 1.5;
}

/// Corner radius scale.
abstract final class BtdtRadii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double pill = 999;
}

/// Non-bouncy motion durations (150–250ms) and curves.
abstract final class BtdtMotion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 200);
  static const Duration slow = Duration(milliseconds: 250);

  static const Curve curveFast = Curves.easeOut;
  static const Curve curveStandard = Curves.easeOutCubic;
  static const Curve curveEditorial = Cubic(0.22, 1.0, 0.36, 1.0);
}
