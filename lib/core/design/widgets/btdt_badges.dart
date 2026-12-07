import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_haptics.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';

/// Selectable or informational pill chip.
class BtdtChip extends StatefulWidget {
  const BtdtChip({
    super.key,
    required this.label,
    this.selected = false,
    this.enabled = true,
    this.isLoading = false,
    this.isError = false,
    this.icon,
    this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final bool isLoading;
  final bool isError;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  State<BtdtChip> createState() => _BtdtChipState();
}

class _BtdtChipState extends State<BtdtChip> {
  bool _pressed = false;

  bool get _interactive => widget.onTap != null && widget.enabled && !widget.isLoading;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final bg = !widget.enabled
        ? c.well
        : widget.isError
            ? c.error.withValues(alpha: 0.14)
            : widget.selected
                ? c.accent
                : _pressed
                    ? c.well
                    : c.surface;
    final fg = !widget.enabled
        ? c.textDisabled
        : widget.isError
            ? c.error
            : widget.selected
                ? c.onAccent
                : c.textPrimary;
    final borderColor = widget.isError
        ? c.error
        : widget.selected
            ? c.accent
            : c.borderStrong;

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
        padding: const EdgeInsets.symmetric(
          horizontal: BtdtSpacing.sm,
          vertical: BtdtSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(BtdtRadii.pill),
          border: Border.all(color: borderColor, width: BtdtSpacing.borderThin),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isLoading) ...[
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  valueColor: AlwaysStoppedAnimation<Color>(fg),
                ),
              ),
              const SizedBox(width: BtdtSpacing.xxs),
            ] else if (widget.icon != null) ...[
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: BtdtSpacing.xxs),
            ],
            Flexible(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BtdtTypography.labelSmall.copyWith(
                  color: fg,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Circular avatar with graceful initials fallback and optional presence dot.
class BtdtAvatar extends StatelessWidget {
  const BtdtAvatar({
    super.key,
    required this.name,
    this.imageProvider,
    this.size = 44,
    this.isOnline,
    this.isLoading = false,
  });

  final String name;
  final ImageProvider<Object>? imageProvider;
  final double size;
  final bool? isOnline;
  final bool isLoading;

  String get _initial {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.substring(0, 1).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final dotSize = (size * 0.26).clamp(8.0, 14.0);

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isLoading ? c.shimmerBase : c.accentTint,
              border: Border.all(color: c.borderStrong, width: BtdtSpacing.borderThin),
              image: (!isLoading && imageProvider != null)
                  ? DecorationImage(image: imageProvider!, fit: BoxFit.cover)
                  : null,
            ),
            alignment: Alignment.center,
            child: (!isLoading && imageProvider == null)
                ? Text(
                    _initial,
                    style: BtdtTypography.titleMedium.copyWith(
                      color: c.accentText,
                      fontSize: size * 0.38,
                    ),
                  )
                : null,
          ),
          if (isOnline != null && !isLoading)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: dotSize,
                height: dotSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isOnline! ? c.success : c.textMuted,
                  border: Border.all(color: c.surface, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Aura score badge using a consistent Material icon (no emoji).
class BtdtAuraBadge extends StatelessWidget {
  const BtdtAuraBadge({
    super.key,
    required this.label,
    this.isError = false,
  });

  final String label;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final fg = isError ? c.error : c.accentText;
    final bg = isError ? c.error.withValues(alpha: 0.14) : c.accentTint;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: BtdtSpacing.xs,
        vertical: BtdtSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(BtdtRadii.pill),
        border: Border.all(
          color: isError ? c.error : c.accent.withValues(alpha: 0.35),
          width: BtdtSpacing.borderThin,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_rounded, size: 13, color: fg),
          const SizedBox(width: BtdtSpacing.xxs),
          Text(
            label,
            style: BtdtTypography.labelSmall.copyWith(color: fg),
          ),
        ],
      ),
    );
  }
}
