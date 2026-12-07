import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_haptics.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';

enum BtdtButtonVariant { primary, secondary, text }

/// Shared BTDT button supporting primary, secondary, and text variants
/// across default, pressed, disabled, loading, and error states.
class BtdtButton extends StatefulWidget {
  const BtdtButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = BtdtButtonVariant.primary,
    this.leadingIcon,
    this.trailingIcon,
    this.isLoading = false,
    this.isError = false,
    this.fullWidth = true,
  });

  const BtdtButton.primary({
    super.key,
    required this.label,
    required this.onPressed,
    this.leadingIcon,
    this.trailingIcon,
    this.isLoading = false,
    this.isError = false,
    this.fullWidth = true,
  }) : variant = BtdtButtonVariant.primary;

  const BtdtButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.leadingIcon,
    this.trailingIcon,
    this.isLoading = false,
    this.isError = false,
    this.fullWidth = true,
  }) : variant = BtdtButtonVariant.secondary;

  const BtdtButton.text({
    super.key,
    required this.label,
    required this.onPressed,
    this.leadingIcon,
    this.trailingIcon,
    this.isLoading = false,
    this.isError = false,
    this.fullWidth = false,
  }) : variant = BtdtButtonVariant.text;

  final String label;
  final VoidCallback? onPressed;
  final BtdtButtonVariant variant;
  final IconData? leadingIcon;
  final IconData? trailingIcon;
  final bool isLoading;
  final bool isError;
  final bool fullWidth;

  @override
  State<BtdtButton> createState() => _BtdtButtonState();
}

class _BtdtButtonState extends State<BtdtButton> {
  bool _pressed = false;

  bool get _enabled => widget.onPressed != null && !widget.isLoading;

  void _handleTap() {
    if (!_enabled) return;
    if (widget.variant == BtdtButtonVariant.primary) {
      BtdtHaptics.primaryAction();
    } else {
      BtdtHaptics.selection();
    }
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;

    final Color bg;
    final Color fg;
    final BorderSide border;

    switch (widget.variant) {
      case BtdtButtonVariant.primary:
        bg = !_enabled
            ? c.well
            : widget.isError
                ? c.error
                : c.accent;
        fg = !_enabled
            ? c.textDisabled
            : widget.isError
                ? BtdtNeutrals.n0
                : c.onAccent;
        border = BorderSide(
          color: !_enabled
              ? c.border
              : widget.isError
                  ? c.error
                  : c.accent,
          width: BtdtSpacing.borderThin,
        );
      case BtdtButtonVariant.secondary:
        bg = _pressed && _enabled ? c.well : c.surface;
        fg = !_enabled
            ? c.textDisabled
            : widget.isError
                ? c.error
                : c.textPrimary;
        border = BorderSide(
          color: widget.isError ? c.error : c.borderStrong,
          width: BtdtSpacing.borderThin,
        );
      case BtdtButtonVariant.text:
        bg = _pressed && _enabled ? c.accentTint : Colors.transparent;
        fg = !_enabled
            ? c.textDisabled
            : widget.isError
                ? c.error
                : c.accentText;
        border = BorderSide.none;
    }

    return Semantics(
      button: true,
      enabled: _enabled,
      child: GestureDetector(
        onTapDown: _enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: _enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: _enabled ? () => setState(() => _pressed = false) : null,
        onTap: _enabled ? _handleTap : null,
        child: AnimatedScale(
          scale: _pressed && _enabled ? 0.98 : 1.0,
          duration: BtdtMotion.fast,
          curve: BtdtMotion.curveFast,
          child: AnimatedContainer(
            duration: BtdtMotion.fast,
            curve: BtdtMotion.curveFast,
            width: widget.fullWidth ? double.infinity : null,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(
              horizontal: BtdtSpacing.lg,
              vertical: BtdtSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(BtdtRadii.pill),
              border: border == BorderSide.none ? null : Border.fromBorderSide(border),
            ),
            child: Row(
              mainAxisSize: widget.fullWidth ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.isLoading) ...[
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(fg),
                    ),
                  ),
                  const SizedBox(width: BtdtSpacing.xs),
                ] else if (widget.leadingIcon != null) ...[
                  Icon(widget.leadingIcon, size: 18, color: fg),
                  const SizedBox(width: BtdtSpacing.xs),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: BtdtTypography.labelLarge.copyWith(color: fg),
                  ),
                ),
                if (!widget.isLoading && widget.trailingIcon != null) ...[
                  const SizedBox(width: BtdtSpacing.xs),
                  Icon(widget.trailingIcon, size: 18, color: fg),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
