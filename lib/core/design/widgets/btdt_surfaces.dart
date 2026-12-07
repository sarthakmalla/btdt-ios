import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_haptics.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';
import 'btdt_feedback.dart';

/// Tonal surface card with 1px hairline border and zero drop shadows.
class BtdtCard extends StatefulWidget {
  const BtdtCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(BtdtSpacing.md),
    this.isSelected = false,
    this.isDisabled = false,
    this.isLoading = false,
    this.isError = false,
    this.radius = BtdtRadii.lg,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool isSelected;
  final bool isDisabled;
  final bool isLoading;
  final bool isError;
  final double radius;

  @override
  State<BtdtCard> createState() => _BtdtCardState();
}

class _BtdtCardState extends State<BtdtCard> {
  bool _pressed = false;

  bool get _interactive => widget.onTap != null && !widget.isDisabled && !widget.isLoading;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final bg = widget.isDisabled
        ? c.well
        : _pressed && _interactive
            ? c.well
            : c.surface;
    final borderColor = widget.isError
        ? c.error
        : widget.isSelected
            ? c.accent
            : c.border;

    final content = widget.isLoading
        ? const BtdtSkeleton(height: 56, borderRadius: BtdtRadii.sm)
        : widget.child;

    return GestureDetector(
      onTapDown: _interactive ? (_) => setState(() => _pressed = true) : null,
      onTapUp: _interactive ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: _interactive ? () => setState(() => _pressed = false) : null,
      onTap: _interactive
          ? () {
              BtdtHaptics.selection();
              widget.onTap?.call();
            }
          : null,
      child: AnimatedContainer(
        duration: BtdtMotion.fast,
        curve: BtdtMotion.curveFast,
        padding: widget.padding,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: borderColor,
            width: (widget.isSelected || widget.isError)
                ? BtdtSpacing.borderFocus
                : BtdtSpacing.borderThin,
          ),
        ),
        child: Opacity(
          opacity: widget.isDisabled ? 0.6 : 1.0,
          child: content,
        ),
      ),
    );
  }
}

/// Consistent BTDT list row with leading slot, title/subtitle, trailing slot,
/// and all interaction states.
class BtdtListTile extends StatelessWidget {
  const BtdtListTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.isDisabled = false,
    this.isLoading = false,
    this.isError = false,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool isDisabled;
  final bool isLoading;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;

    return BtdtCard(
      onTap: onTap,
      isDisabled: isDisabled,
      isLoading: isLoading,
      isError: isError,
      padding: const EdgeInsets.symmetric(
        horizontal: BtdtSpacing.md,
        vertical: BtdtSpacing.sm,
      ),
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: BtdtSpacing.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BtdtTypography.titleMedium.copyWith(
                    color: isError ? c.error : c.textPrimary,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BtdtTypography.bodyMedium.copyWith(
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: BtdtSpacing.xs),
            trailing!,
          ],
        ],
      ),
    );
  }
}
