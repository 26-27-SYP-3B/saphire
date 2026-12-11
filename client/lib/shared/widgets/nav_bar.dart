import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';

/// The three screens the app moves between. Phone and desktop show the same three, because a
/// library, a search and a start page are all the navigation a client needs.
const navItems = [
  (label: 'Home', icon: Icons.home_filled, to: '/home'),
  (label: 'Suche', icon: Icons.search, to: '/search'),
  (label: 'Bibliothek', icon: Icons.library_books, to: '/library'),
];

/// The navigation, as the sidebar column or as the row at the bottom of a phone. The selected
/// item is a quiet raised surface; the accent marks it, nothing glows.
class NavBar extends StatelessWidget {
  const NavBar({super.key, required this.selected, this.vertical = true});

  final String selected;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);

    Widget entry(String label, IconData icon, String to) {
      final isCurrent = to == selected;
      const radius = BorderRadius.all(Radius.circular(8));

      return Semantics(
        button: true,
        selected: isCurrent,
        child: InkWell(
          onTap: isCurrent ? null : () => context.go(to),
          borderRadius: radius,
          hoverColor: t.bgHover,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: vertical
                ? const EdgeInsets.fromLTRB(12, 10, 12, 10)
                : const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
            decoration: BoxDecoration(
              color: isCurrent ? t.bgRaised : Colors.transparent,
              borderRadius: radius,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: isCurrent ? t.accentText : t.textMuted,
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: isCurrent ? t.text : t.textMuted,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (vertical) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in navItems)
            if (item.to != '/library')
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: entry(item.label, item.icon, item.to),
              ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      decoration: BoxDecoration(
        color: t.bgSubtle,
        border: Border(top: BorderSide(color: t.border)),
      ),
      child: Row(
        children: [
          for (final item in navItems)
            Expanded(
              child: Center(child: entry(item.label, item.icon, item.to)),
            ),
        ],
      ),
    );
  }
}
