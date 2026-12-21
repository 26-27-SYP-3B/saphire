import 'package:flutter/material.dart';

import '../../app/theme.dart';
import 'dream.dart';

/// One line in the shortcut help: the keys and what they do.
class AppShortcut {
  const AppShortcut(this.keys, this.action);

  final String keys;
  final String action;
}

/// What the app listens for while no text field has the focus.
const appShortcuts = <AppShortcut>[
  AppShortcut('Leertaste', 'Abspielen oder pausieren'),
  AppShortcut('← / →', '5 Sekunden zurück oder vor'),
  AppShortcut('Umschalt + ← / →', 'Vorheriges oder nächstes Lied'),
  AppShortcut('↑ / ↓', 'Lauter oder leiser'),
  AppShortcut('M', 'Stumm schalten'),
  AppShortcut('L', 'Gefällt mir'),
  AppShortcut('Q', 'Warteschlange öffnen oder schließen'),
  AppShortcut('P', 'Player öffnen'),
  AppShortcut('Strg/Cmd + K', 'Suche öffnen'),
  AppShortcut('Esc', 'Overlay schließen'),
  AppShortcut('F1', 'Diese Übersicht'),
];

/// The shortcut overview. F1 and the sidebar button open it; a first-run user should not have
/// to guess that a music app listens to the keyboard.
Future<void> showShortcutHelp(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final t = DreamTokens.of(context);

      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(child: DreamTitle('Tastenkürzel')),
                    IconButton(
                      tooltip: 'Schließen',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Gelten, wenn kein Textfeld aktiv ist.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: t.textMuted,
                  ),
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final shortcut in appShortcuts)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 150,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: DreamBadge(
                                      color: t.bgSubtle,
                                      borderColor: t.border,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        shortcut.keys,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    shortcut.action,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
