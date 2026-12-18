import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// A flat card in the dreamUI surface language: one quiet border, a small radius, and no
/// gradient or blur. The soft shadow is opt-in for the few things that float above the page
/// (dialogs, the auth card, a detached queue overlay).
class DreamCard extends StatelessWidget {
  const DreamCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.radius = 16,
    this.color,
    this.borderColor,
    this.shadow = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final double radius;
  final Color? color;
  final Color? borderColor;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final t = DreamTokens.of(context);
    final rounded = BorderRadius.circular(radius);
    return Container(
      width: width,
      height: height,
      margin: margin,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? t.surface,
        borderRadius: rounded,
        border: Border.all(color: borderColor ?? t.border),
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: t.shadowSoft,
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      // Ink and ListTiles need a Material above the card's own fill; otherwise the nearest
      // Material is the page and the card's colour hides the feedback.
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
  }
}

/// A small muted capsule for a badge, count, or selected filter. It is deliberately not a
/// button; the interactive chips use the theme's ChipTheme.
class DreamBadge extends StatelessWidget {
  const DreamBadge({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    this.margin,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final t = DreamTokens.of(context);
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? t.bgRaised,
        borderRadius: BorderRadius.circular(8),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: child,
    );
  }
}

/// The page title in the dreamUI voice: serif, sentence case, and no decorative gradient.
class DreamTitle extends StatelessWidget {
  const DreamTitle(this.text, {super.key, this.style, this.maxLines = 2});

  final String text;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style ?? Theme.of(context).textTheme.displaySmall,
    );
  }
}
