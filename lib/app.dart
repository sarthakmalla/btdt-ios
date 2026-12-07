import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

import 'core/design/component_gallery_screen.dart';
import 'core/design/design.dart';

class BtdtApp extends StatefulWidget {
  const BtdtApp({super.key});

  @override
  State<BtdtApp> createState() => _BtdtAppState();
}

class _BtdtAppState extends State<BtdtApp> {
  bool _isDarkMode = true;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BtdtTheme.light(),
      darkTheme: BtdtTheme.dark(),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: kDebugMode
          ? ComponentGalleryScreen(
              isDarkMode: _isDarkMode,
              onToggleTheme: () => setState(() => _isDarkMode = !_isDarkMode),
            )
          : const _PlaceholderHome(),
    );
  }
}

class _PlaceholderHome extends StatelessWidget {
  const _PlaceholderHome();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: BtdtAppBar(title: l10n.appTitle),
      body: BtdtEmptyStateView(
        icon: Icons.school_rounded,
        title: l10n.appTitle,
        subtitle: l10n.emptyMentorsSubtitle,
      ),
    );
  }
}
