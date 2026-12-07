import 'package:flutter/services.dart';

/// Haptics helper: light impact on primary actions, selection feedback on toggles.
abstract final class BtdtHaptics {
  static Future<void> primaryAction() => HapticFeedback.lightImpact();

  static Future<void> selection() => HapticFeedback.selectionClick();
}
