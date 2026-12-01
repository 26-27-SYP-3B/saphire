import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import 'glass.dart';

/// The three screens the app moves between. Phone and desktop show the same three, because a
/// library, a search and a start page are all the navigation a client needs.
const navItems = [
  (label: 'Home', icon: Icons.home_filled, to: '/home'),
  (label: 'Suche', icon: Icons.search, to: '/search'),
  (label: 'Bibliothek', icon: Icons.library_books, to: '/library'),
];

/// The navigation, as the sidebar column or as the floating glass dock at the bottom of a phone.
/// `selected` is the route this page is on, so the current item is lit. A destination without a
/// screen is not drawn: a label that cannot be tapped would look like a broken button.
class NavBar extends StatelessWidget {
  const NavBar({super.key, required this.selected, this.vertical = true});

  final String selected;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget entry(String label, IconData icon, String to) {
      final isCurrent = to == selected;
      final radius = BorderRadius.circular(15);

      final row = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 22,
            color: isCurrent ? accentBright : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: isCurrent ? scheme.onSurface : scheme.onSurfaceVariant,
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
          if (isCurrent && vertical) ...[
            const Spacer(),
            Container(
              width: 5,
              height: 5,
              decoration: const BoxDecoration(
                color: accentBright,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      );

      return Semantics(
        button: true,
        selected: isCurrent,
        child: InkWell(
          onTap: isCurrent ? null : () => context.go(to),
          borderRadius: radius,
          hoverColor: Colors.white.withValues(alpha: 0.06),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: vertical
                ? const EdgeInsets.fromLTRB(11, 10, 11, 10)
                : const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: isCurrent
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        accent.withValues(alpha: 0.32),
                        accentViolet.withValues(alpha: 0.16),
                      ],
                    )
                  : null,
              border: Border.all(
                color: isCurrent ? glassBorder : Colors.transparent,
              ),
              boxShadow: isCurrent
                  ? [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.18),
                        blurRadius: 18,
                        spreadRadius: -4,
                      ),
                    ]
                  : null,
            ),
            child: row,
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

    return GlassPanel(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      radius: 24,
      blur: 22,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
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
