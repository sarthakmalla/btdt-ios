import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';
import 'btdt_buttons.dart';

/// Shows a tonal BTDT bottom sheet with 1px top border and zero drop shadows.
Future<T?> showBtdtBottomSheet<T>({
  required BuildContext context,
  required String title,
  required Widget child,
  String? closeTooltip,
}) {
  final c = context.btdtColors;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.surface,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(BtdtRadii.xl)),
      side: BorderSide(color: c.borderStrong, width: BtdtSpacing.borderThin),
    ),
    builder: (sheetCtx) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: BtdtSpacing.lg,
            right: BtdtSpacing.lg,
            top: BtdtSpacing.sm,
            bottom: BtdtSpacing.lg + MediaQuery.viewInsetsOf(sheetCtx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.borderStrong,
                    borderRadius: BorderRadius.circular(BtdtRadii.pill),
                  ),
                ),
              ),
              const SizedBox(height: BtdtSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BtdtTypography.headlineMedium.copyWith(color: c.textPrimary),
                    ),
                  ),
                  IconButton(
                    tooltip: closeTooltip,
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    icon: Icon(Icons.close_rounded, color: c.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: BtdtSpacing.sm),
              child,
            ],
          ),
        ),
      );
    },
  );
}

/// Shows a tonal BTDT confirmation/alert dialog with 1px border.
Future<bool?> showBtdtDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  bool isDestructive = false,
}) {
  final c = context.btdtColors;
  return showDialog<bool>(
    context: context,
    builder: (dialogCtx) {
      return Dialog(
        backgroundColor: c.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BtdtRadii.xl),
          side: BorderSide(color: c.borderStrong, width: BtdtSpacing.borderThin),
        ),
        child: Padding(
          padding: const EdgeInsets.all(BtdtSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: BtdtTypography.titleMedium.copyWith(color: c.textPrimary),
              ),
              const SizedBox(height: BtdtSpacing.xs),
              Text(
                message,
                style: BtdtTypography.bodyMedium.copyWith(color: c.textSecondary),
              ),
              const SizedBox(height: BtdtSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: BtdtButton.secondary(
                      label: cancelLabel,
                      onPressed: () => Navigator.of(dialogCtx).pop(false),
                    ),
                  ),
                  const SizedBox(width: BtdtSpacing.sm),
                  Expanded(
                    child: BtdtButton.primary(
                      label: confirmLabel,
                      isError: isDestructive,
                      onPressed: () => Navigator.of(dialogCtx).pop(true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

enum BtdtSnackbarTone { neutral, success, error, warning }

/// Displays a consistent floating BTDT snackbar.
void showBtdtSnackbar(
  BuildContext context, {
  required String message,
  BtdtSnackbarTone tone = BtdtSnackbarTone.neutral,
}) {
  final c = context.btdtColors;
  final IconData icon;
  final Color iconColor;

  switch (tone) {
    case BtdtSnackbarTone.success:
      icon = Icons.check_circle_outline_rounded;
      iconColor = c.success;
    case BtdtSnackbarTone.error:
      icon = Icons.error_outline_rounded;
      iconColor = c.error;
    case BtdtSnackbarTone.warning:
      icon = Icons.warning_amber_rounded;
      iconColor = c.warning;
    case BtdtSnackbarTone.neutral:
      icon = Icons.info_outline_rounded;
      iconColor = c.info;
  }

  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Row(
          children: [
            Icon(icon, size: 18, color: iconColor),
            const SizedBox(width: BtdtSpacing.xs),
            Expanded(
              child: Text(
                message,
                style: BtdtTypography.bodyMedium.copyWith(color: c.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
}
