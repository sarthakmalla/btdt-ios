import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_haptics.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';

/// Capsule text input supporting default, focused/pressed, disabled, loading, and error states.
class BtdtTextField extends StatefulWidget {
  const BtdtTextField({
    super.key,
    this.controller,
    this.hintText,
    this.labelText,
    this.errorText,
    this.prefixIcon,
    this.suffix,
    this.obscureText = false,
    this.enabled = true,
    this.isLoading = false,
    this.keyboardType,
    this.textInputAction,
    this.maxLines = 1,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController? controller;
  final String? hintText;
  final String? labelText;
  final String? errorText;
  final IconData? prefixIcon;
  final Widget? suffix;
  final bool obscureText;
  final bool enabled;
  final bool isLoading;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<BtdtTextField> createState() => _BtdtTextFieldState();
}

class _BtdtTextFieldState extends State<BtdtTextField> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final hasError = widget.errorText != null && widget.errorText!.isNotEmpty;
    final borderColor = !widget.enabled
        ? c.border
        : hasError
            ? c.error
            : _focused
                ? c.accent
                : c.borderStrong;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.labelText != null) ...[
          Text(
            widget.labelText!.toUpperCase(),
            style: BtdtTypography.labelSmall.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: BtdtSpacing.xxs),
        ],
        AnimatedContainer(
          duration: BtdtMotion.fast,
          curve: BtdtMotion.curveFast,
          decoration: BoxDecoration(
            color: widget.enabled ? c.surface : c.well,
            borderRadius: BorderRadius.circular(
              widget.maxLines > 1 ? BtdtRadii.lg : BtdtRadii.pill,
            ),
            border: Border.all(
              color: borderColor,
              width: (_focused || hasError)
                  ? BtdtSpacing.borderFocus
                  : BtdtSpacing.borderThin,
            ),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: BtdtSpacing.md,
            vertical: BtdtSpacing.xs,
          ),
          child: Row(
            children: [
              if (widget.prefixIcon != null) ...[
                Icon(
                  widget.prefixIcon,
                  size: 18,
                  color: widget.enabled ? c.textSecondary : c.textDisabled,
                ),
                const SizedBox(width: BtdtSpacing.xs),
              ],
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focusNode,
                  enabled: widget.enabled && !widget.isLoading,
                  obscureText: widget.obscureText,
                  keyboardType: widget.keyboardType,
                  textInputAction: widget.textInputAction,
                  maxLines: widget.maxLines,
                  onChanged: widget.onChanged,
                  onSubmitted: widget.onSubmitted,
                  style: BtdtTypography.bodyLarge.copyWith(
                    color: widget.enabled ? c.textPrimary : c.textDisabled,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: widget.hintText,
                    hintStyle: BtdtTypography.bodyLarge.copyWith(color: c.textMuted),
                    contentPadding: const EdgeInsets.symmetric(vertical: BtdtSpacing.xxs),
                  ),
                ),
              ),
              if (widget.isLoading)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(c.accent),
                  ),
                )
              else if (widget.suffix != null)
                widget.suffix!,
            ],
          ),
        ),
        if (hasError) ...[
          const SizedBox(height: BtdtSpacing.xxs),
          Row(
            children: [
              Icon(Icons.error_outline_rounded, size: 14, color: c.error),
              const SizedBox(width: BtdtSpacing.xxs),
              Expanded(
                child: Text(
                  widget.errorText!,
                  style: BtdtTypography.bodyMedium.copyWith(color: c.error),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Pill search field with clear button and all standard input states.
class BtdtSearchField extends StatelessWidget {
  const BtdtSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.clearTooltip,
    this.enabled = true,
    this.isLoading = false,
    this.errorText,
    this.onChanged,
    this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final String clearTooltip;
  final bool enabled;
  final bool isLoading;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        return BtdtTextField(
          controller: controller,
          hintText: hintText,
          enabled: enabled,
          isLoading: isLoading,
          errorText: errorText,
          prefixIcon: Icons.search_rounded,
          textInputAction: TextInputAction.search,
          onChanged: onChanged,
          suffix: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: clearTooltip,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  icon: Icon(Icons.close_rounded, size: 18, color: c.textSecondary),
                  onPressed: enabled
                      ? () {
                          BtdtHaptics.selection();
                          controller.clear();
                          onChanged?.call('');
                          onClear?.call();
                        }
                      : null,
                ),
        );
      },
    );
  }
}
