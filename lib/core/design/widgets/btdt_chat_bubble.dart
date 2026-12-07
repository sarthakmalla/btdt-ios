import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';

enum BtdtMessageStatus { sent, sending, error }

/// Chat bubble for Safe-Chat supporting incoming/outgoing, attachments, sending, and error states.
class BtdtChatBubble extends StatelessWidget {
  const BtdtChatBubble({
    super.key,
    required this.text,
    required this.timestamp,
    required this.isFromMe,
    this.status = BtdtMessageStatus.sent,
    this.attachmentName,
    this.attachmentIcon,
    this.retryLabel,
    this.onRetry,
  });

  final String text;
  final String timestamp;
  final bool isFromMe;
  final BtdtMessageStatus status;
  final String? attachmentName;
  final IconData? attachmentIcon;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final bg = status == BtdtMessageStatus.error
        ? c.error.withValues(alpha: 0.14)
        : isFromMe
            ? c.accent
            : c.surface;
    final fg = status == BtdtMessageStatus.error
        ? c.error
        : isFromMe
            ? c.onAccent
            : c.textPrimary;
    final borderColor = status == BtdtMessageStatus.error
        ? c.error
        : isFromMe
            ? c.accent
            : c.border;

    return Align(
      alignment: isFromMe ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        child: Column(
          crossAxisAlignment:
              isFromMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: BtdtSpacing.md,
                vertical: BtdtSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(BtdtRadii.lg),
                  topRight: const Radius.circular(BtdtRadii.lg),
                  bottomLeft: Radius.circular(isFromMe ? BtdtRadii.lg : BtdtRadii.sm),
                  bottomRight: Radius.circular(isFromMe ? BtdtRadii.sm : BtdtRadii.lg),
                ),
                border: Border.all(color: borderColor, width: BtdtSpacing.borderThin),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (attachmentName != null) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          attachmentIcon ?? Icons.description_rounded,
                          size: 16,
                          color: fg,
                        ),
                        const SizedBox(width: BtdtSpacing.xs),
                        Flexible(
                          child: Text(
                            attachmentName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BtdtTypography.labelLarge.copyWith(color: fg),
                          ),
                        ),
                      ],
                    ),
                    if (text.isNotEmpty) const SizedBox(height: BtdtSpacing.xs),
                  ],
                  if (text.isNotEmpty)
                    Text(
                      text,
                      style: BtdtTypography.bodyLarge.copyWith(color: fg),
                    ),
                ],
              ),
            ),
            const SizedBox(height: BtdtSpacing.xxs),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timestamp,
                  style: BtdtTypography.labelSmall.copyWith(color: c.textMuted),
                ),
                if (status == BtdtMessageStatus.sending) ...[
                  const SizedBox(width: BtdtSpacing.xxs),
                  SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      valueColor: AlwaysStoppedAnimation<Color>(c.textMuted),
                    ),
                  ),
                ],
                if (status == BtdtMessageStatus.error && onRetry != null) ...[
                  const SizedBox(width: BtdtSpacing.xs),
                  GestureDetector(
                    onTap: onRetry,
                    child: Text(
                      retryLabel ?? '',
                      style: BtdtTypography.labelSmall.copyWith(color: c.error),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
