import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../shared/widgets/glass.dart';
import '../../shared/widgets/saphire_logo.dart';

/// Shared layout for login and registration: dark surface, narrow column,
/// brand name on top, then heading, fields, button and the link to the other page.
class AuthPage extends StatelessWidget {
  const AuthPage({
    super.key,
    required this.title,
    required this.formKey,
    required this.fields,
    required this.buttonLabel,
    required this.onSubmitted,
    this.linkQuestion,
    this.linkLabel,
    this.linkTo,
    this.note,
    this.footer,
  });

  final String title;
  final GlobalKey<FormState> formKey;
  final List<Widget> fields;
  final String buttonLabel;
  final VoidCallback? onSubmitted;

  /// The link to the other page. All three null: the page shows no link.
  final String? linkQuestion;
  final String? linkLabel;
  final String? linkTo;

  /// What happened after the button: the server's message.
  final String? note;

  /// What stands under the link to the other page: the way without account and without server.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final label = linkLabel;

    return Scaffold(
      backgroundColor: Colors.transparent,
      // A phone's status and navigation bars are not app area: without this the last row
      // can end up under the navigation bar and cannot be scrolled into view.
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  // Without a fixed width the fields here would have no bounded space.
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final columnWidth = constraints.maxWidth < 420.0
                          ? constraints.maxWidth
                          : 420.0;

                      return SizedBox(
                        width: columnWidth,
                        child: GlassPanel(
                          radius: 32,
                          blur: 30,
                          padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const _LogoGlow(size: 54),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'SAPHIRE',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: accentBright,
                                                letterSpacing: 4,
                                              ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'MUSIC, IN FOCUS',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: muted,
                                                letterSpacing: 1.8,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  GlassPill(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    child: Icon(
                                      Icons.lock_outline,
                                      size: 14,
                                      color: accentBright,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              Text(title, style: theme.textTheme.displaySmall),
                              const SizedBox(height: 6),
                              Text(
                                'Deine Musik. Deine Regeln. Ein Raum, der nur dir gehört.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: muted,
                                ),
                              ),
                              const SizedBox(height: 20),
                              Form(
                                key: formKey,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: fields,
                                ),
                              ),
                              if (note != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: scheme.error.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: scheme.error.withValues(
                                        alpha: 0.38,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    note!,
                                    style: TextStyle(color: scheme.error),
                                  ),
                                ),
                              ],
                              if (label != null) ...[
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      linkQuestion ?? '',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: muted),
                                    ),
                                    TextButton(
                                      onPressed: () => context.go(linkTo!),
                                      child: Text(label),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: onSubmitted,
                                  child: Text(buttonLabel),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            // The way without a server is a choice on the first start, not a footnote: it is
            // pinned below the scrolling form, so a large system font or a short screen
            // cannot push it out of sight.
            if (footer != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SizedBox(
                    width: double.infinity,
                    child: GlassPill(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      child: footer!,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The logo with a cold halo behind it, so the brand mark reads as a lit object on the glass.
class _LogoGlow extends StatelessWidget {
  const _LogoGlow({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  accent.withValues(alpha: 0.38),
                  accentViolet.withValues(alpha: 0.16),
                  Colors.transparent,
                ],
                stops: const [0, 0.55, 1],
              ),
            ),
            child: SizedBox(width: size, height: size),
          ),
          SaphireLogo(size: size * 0.78),
        ],
      ),
    );
  }
}
