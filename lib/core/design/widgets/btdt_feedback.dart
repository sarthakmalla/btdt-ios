import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';
import 'btdt_buttons.dart';

/// Tonal skeleton loader with subtle non-bouncy pulse.
class BtdtSkeleton extends StatefulWidget {
  const BtdtSkeleton({
    super.key,
    this.width = double.infinity,
    required this.height,
    this.borderRadius = BtdtRadii.md,
  });

  final double width;
  final double height;
  final double borderRadius;

  @override
  State<BtdtSkeleton> createState() => _BtdtSkeletonState();
}

class _BtdtSkeletonState extends State<BtdtSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: Color.lerp(c.shimmerBase, c.shimmerHighlight, _controller.value),
            borderRadius: BorderRadius.circular(widget.borderRadius),
          ),
        );
      },
    );
  }
}

/// Consistent empty-state and error-recovery view with icon, title, subtitle, and optional CTA.
class BtdtEmptyStateView extends StatelessWidget {
  const BtdtEmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final iconColor = isError ? c.error : c.accentText;
    final iconBg = isError ? c.error.withValues(alpha: 0.14) : c.accentTint;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(BtdtSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: iconBg,
                shape: BoxShape.circle,
                border: Border.all(color: c.border, width: BtdtSpacing.borderThin),
              ),
              child: Icon(icon, size: 26, color: iconColor),
            ),
            const SizedBox(height: BtdtSpacing.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: BtdtTypography.titleMedium.copyWith(color: c.textPrimary),
            ),
            const SizedBox(height: BtdtSpacing.xs),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: BtdtTypography.bodyMedium.copyWith(color: c.textSecondary),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: BtdtSpacing.lg),
              BtdtButton.secondary(
                label: actionLabel!,
                onPressed: onAction,
                fullWidth: false,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
