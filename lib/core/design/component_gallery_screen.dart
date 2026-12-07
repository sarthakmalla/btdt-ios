import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

import 'design.dart';

/// Debug-only Component Gallery showcasing every BTDT component in light & dark mode.
class ComponentGalleryScreen extends StatefulWidget {
  const ComponentGalleryScreen({
    super.key,
    required this.isDarkMode,
    required this.onToggleTheme,
  });

  final bool isDarkMode;
  final VoidCallback onToggleTheme;

  @override
  State<ComponentGalleryScreen> createState() => _ComponentGalleryScreenState();
}

class _ComponentGalleryScreenState extends State<ComponentGalleryScreen> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _inputController = TextEditingController();
  bool _chipSelected = true;
  int _navIndex = 1;

  @override
  void dispose() {
    _searchController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    assert(kDebugMode, 'ComponentGalleryScreen is debug-only.');
    final l10n = AppLocalizations.of(context);
    final c = context.btdtColors;

    return Scaffold(
      appBar: BtdtAppBar(
        title: l10n.componentGalleryTitle,
        actions: [
          IconButton(
            tooltip: l10n.toggleThemeTooltip,
            onPressed: () {
              BtdtHaptics.selection();
              widget.onToggleTheme();
            },
            icon: Icon(
              widget.isDarkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              color: c.accentText,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(BtdtSpacing.md),
        children: [
          _SectionHeader(title: 'Typography (7-Step, 2 Weights)'),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Display Large 28', style: BtdtTypography.displayLarge),
                Text('Headline Medium 22', style: BtdtTypography.headlineMedium),
                Text('Title Medium 17', style: BtdtTypography.titleMedium),
                Text('Body Large 15 — Visa prep at TU Munich', style: BtdtTypography.bodyLarge),
                Text(
                  'Body Medium 13 — Verified senior from Pune',
                  style: BtdtTypography.bodyMedium.copyWith(color: c.textSecondary),
                ),
                Text('Label Large 14', style: BtdtTypography.labelLarge),
                Text(
                  'LABEL SMALL 11 · INDIA TO GERMANY',
                  style: BtdtTypography.labelSmall.copyWith(color: c.accentText),
                ),
              ],
            ),
          ),
          const SizedBox(height: BtdtSpacing.lg),
          _SectionHeader(title: 'Buttons (All States)'),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtButton.primary(
            label: 'Book 1-on-1 Voice Call',
            trailingIcon: Icons.arrow_forward_rounded,
            onPressed: () => showBtdtSnackbar(
              context,
              message: 'Primary action triggered',
              tone: BtdtSnackbarTone.success,
            ),
          ),
          const SizedBox(height: BtdtSpacing.xs),
          const BtdtButton.primary(
            label: 'Processing Payment',
            isLoading: true,
            onPressed: null,
          ),
          const SizedBox(height: BtdtSpacing.xs),
          const BtdtButton.primary(
            label: 'Disabled Primary',
            onPressed: null,
          ),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtButton.primary(
            label: 'Payment Failed — Retry',
            isError: true,
            onPressed: () {},
          ),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtButton.secondary(
            label: 'Message Mentor',
            leadingIcon: Icons.chat_bubble_outline_rounded,
            onPressed: () => showBtdtDialog(
              context: context,
              title: 'Safe Student Protocol',
              message: 'Keep all chats inside BTDT. Never share phone numbers or external apps.',
              confirmLabel: l10n.confirmButtonLabel,
              cancelLabel: l10n.cancelButtonLabel,
            ),
          ),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtButton.text(
            label: 'Open Relocation Kit Sheet',
            onPressed: () => showBtdtBottomSheet<void>(
              context: context,
              title: 'Pre-Arrival Checklist',
              closeTooltip: l10n.closeButtonLabel,
              child: const BtdtListTile(
                title: 'Blocked Account (Expatrio / Coracle)',
                subtitle: 'Confirm €11,904 balance before your VFS appointment.',
              ),
            ),
          ),
          const SizedBox(height: BtdtSpacing.lg),
          _SectionHeader(title: 'Inputs & Search'),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtSearchField(
            controller: _searchController,
            hintText: l10n.searchMentorsHint,
            clearTooltip: l10n.clearSearchLabel,
          ),
          const SizedBox(height: BtdtSpacing.sm),
          BtdtTextField(
            controller: _inputController,
            labelText: 'University Email',
            hintText: 'aarav@tum.de',
            prefixIcon: Icons.mail_outline_rounded,
          ),
          const SizedBox(height: BtdtSpacing.sm),
          const BtdtTextField(
            labelText: 'University Email (Error)',
            hintText: 'user@gmail.com',
            errorText: 'Use an official TU Munich domain email.',
            prefixIcon: Icons.mail_outline_rounded,
          ),
          const SizedBox(height: BtdtSpacing.sm),
          const BtdtTextField(
            labelText: 'Disabled Input',
            hintText: 'Verified: TUM',
            enabled: false,
          ),
          const SizedBox(height: BtdtSpacing.lg),
          _SectionHeader(title: 'Avatars, Badges, Chips & List Tiles'),
          const SizedBox(height: BtdtSpacing.xs),
          Wrap(
            spacing: BtdtSpacing.xs,
            runSpacing: BtdtSpacing.xs,
            children: [
              BtdtChip(
                label: 'Top Aura',
                selected: _chipSelected,
                icon: Icons.auto_awesome_rounded,
                onTap: () => setState(() => _chipSelected = !_chipSelected),
              ),
              const BtdtChip(label: 'Online Now', icon: Icons.circle),
              const BtdtChip(label: 'Disabled', enabled: false),
              const BtdtChip(label: 'Error', isError: true),
            ],
          ),
          const SizedBox(height: BtdtSpacing.sm),
          BtdtListTile(
            leading: const BtdtAvatar(name: 'Aarav Sharma', isOnline: true),
            title: 'Aarav Sharma',
            subtitle: 'M.Sc. Informatics · TU Munich',
            trailing: BtdtAuraBadge(label: l10n.auraScoreLabel(99)),
            onTap: () {},
          ),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtListTile(
            leading: const BtdtAvatar(name: '', isOnline: false),
            title: 'Alexandrina Bartholomew-Krishnamurthy-Venkataraman',
            subtitle: 'Rheinisch-Westfälische Technische Hochschule Aachen (RWTH)',
            trailing: BtdtAuraBadge(label: l10n.auraScoreLabel(95)),
          ),
          const SizedBox(height: BtdtSpacing.lg),
          _SectionHeader(title: 'Chat Bubbles & Skeletons'),
          const SizedBox(height: BtdtSpacing.xs),
          const BtdtChatBubble(
            text: 'Checked your VPD scan — upload it to TUMonline before Friday.',
            timestamp: '09:41',
            isFromMe: false,
            attachmentName: 'VPD_Checklist_2026.pdf',
          ),
          const SizedBox(height: BtdtSpacing.xs),
          const BtdtChatBubble(
            text: 'Thanks! Let us meet @ 5 PM CET on the voice call.',
            timestamp: '09:42',
            isFromMe: true,
            status: BtdtMessageStatus.sending,
          ),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtChatBubble(
            text: 'Could not deliver message.',
            timestamp: '09:43',
            isFromMe: true,
            status: BtdtMessageStatus.error,
            retryLabel: l10n.retryButtonLabel,
            onRetry: () {},
          ),
          const SizedBox(height: BtdtSpacing.sm),
          const BtdtSkeleton(height: 64),
          const SizedBox(height: BtdtSpacing.lg),
          _SectionHeader(title: 'Empty State'),
          const SizedBox(height: BtdtSpacing.xs),
          BtdtCard(
            child: BtdtEmptyStateView(
              icon: Icons.school_rounded,
              title: l10n.emptyMentorsTitle,
              subtitle: l10n.emptyMentorsSubtitle,
              actionLabel: l10n.retryButtonLabel,
              onAction: () {},
            ),
          ),
        ],
      ),
      bottomNavigationBar: BtdtBottomNavBar(
        currentIndex: _navIndex,
        onTap: (idx) => setState(() => _navIndex = idx),
        items: [
          BtdtNavItem(label: l10n.navHome, icon: Icons.home_rounded),
          BtdtNavItem(label: l10n.navMentors, icon: Icons.people_rounded),
          BtdtNavItem(label: l10n.navChat, icon: Icons.chat_bubble_rounded, hasBadge: true),
          BtdtNavItem(label: l10n.navKit, icon: Icons.work_rounded),
          BtdtNavItem(label: l10n.navSessions, icon: Icons.calendar_today_rounded),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.btdtColors;
    return Text(
      title.toUpperCase(),
      style: BtdtTypography.labelSmall.copyWith(color: c.accentText),
    );
  }
}
