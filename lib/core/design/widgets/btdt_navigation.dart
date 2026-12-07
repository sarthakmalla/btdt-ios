import 'package:flutter/material.dart';

import '../btdt_colors.dart';
import '../btdt_haptics.dart';
import '../btdt_spacing.dart';
import '../btdt_typography.dart';

/// Consistent flat app bar with 1px bottom hairline border.
class BtdtAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BtdtAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions,
  });

  final String title;
  final Widget? leading;
  final List<Widget>? actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    return AppBar(
      backgroundColor: c.background,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      leading: leading,
      actions: actions,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: BtdtTypography.titleMedium.copyWith(color: c.textPrimary),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(BtdtSpacing.borderThin),
        child: Container(height: BtdtSpacing.borderThin, color: c.border),
      ),
    );
  }
}

class BtdtNavItem {
  const BtdtNavItem({
    required this.label,
    required this.icon,
    this.hasBadge = false,
  });

  final String label;
  final IconData icon;
  final bool hasBadge;
}

/// Floating pill bottom navigation bar with 1px border, unread badge dot, and haptics.
class BtdtBottomNavBar extends StatelessWidget {
  const BtdtBottomNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  final List<BtdtNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          BtdtSpacing.md,
          BtdtSpacing.xs,
          BtdtSpacing.md,
          BtdtSpacing.xs,
        ),
        child: Container(
          padding: const EdgeInsets.all(BtdtSpacing.xxs),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(BtdtRadii.pill),
            border: Border.all(color: c.borderStrong, width: BtdtSpacing.borderThin),
          ),
          child: Row(
            children: [
              for (int i = 0; i < items.length; i++)
                Expanded(
                  child: _NavTabButton(
                    item: items[i],
                    selected: i == currentIndex,
                    onTap: () {
                      if (i != currentIndex) {
                        BtdtHaptics.selection();
                        onTap(i);
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavTabButton extends StatelessWidget {
  const _NavTabButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final BtdtNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    final fg = selected ? c.accentText : c.textSecondary;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: BtdtMotion.normal,
        curve: BtdtMotion.curveStandard,
        padding: const EdgeInsets.symmetric(vertical: BtdtSpacing.xs),
        decoration: BoxDecoration(
          color: selected ? c.accentTint : Colors.transparent,
          borderRadius: BorderRadius.circular(BtdtRadii.pill),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(item.icon, size: 20, color: fg),
                if (item.hasBadge)
                  Positioned(
                    right: -4,
                    top: -2,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: c.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BtdtTypography.labelSmall.copyWith(
                color: fg,
                fontSize: 10,
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
