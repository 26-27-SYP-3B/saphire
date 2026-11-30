import 'dart:ui';

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// The light behind every route: a deep ink wash with three soft colour fields and a faint grid.
/// It is static on purpose — the app is a player, not a screensaver, and a moving background would
/// also keep every widget test from ever settling.
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const RepaintBoundary(
          child: IgnorePointer(child: CustomPaint(painter: _AmbientPainter())),
        ),
        child,
      ],
    );
  }
}

class _AmbientPainter extends CustomPainter {
  const _AmbientPainter();

  void _blob(
    Canvas canvas,
    Size size,
    Offset center,
    double radius,
    Color color,
    double alpha,
  ) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    final shader = RadialGradient(
      colors: [
        color.withValues(alpha: alpha),
        color.withValues(alpha: 0),
      ],
    ).createShader(rect);
    canvas.drawCircle(center, radius, Paint()..shader = shader);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [ambientTop, ambientBottom],
        ).createShader(bounds),
    );

    _blob(
      canvas,
      size,
      Offset(size.width * 0.12, size.height * 0.02),
      size.width * 0.62,
      accent,
      0.34,
    );
    _blob(
      canvas,
      size,
      Offset(size.width * 0.96, size.height * 0.32),
      size.width * 0.5,
      accentViolet,
      0.26,
    );
    _blob(
      canvas,
      size,
      Offset(size.width * 0.55, size.height * 1.02),
      size.width * 0.72,
      accentBright,
      0.18,
    );

    // A very quiet grid gives the glass an edge to sit on without reading as a pattern.
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.018)
      ..strokeWidth = 1;
    const step = 72.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    // The vignette keeps the centre bright and the corners quiet, the way a lens falloff does.
    final vignette = RadialGradient(
      radius: 1.15,
      colors: [Colors.transparent, Colors.black.withValues(alpha: 0.62)],
      stops: const [0.48, 1],
    ).createShader(bounds);
    canvas.drawRect(bounds, Paint()..shader = vignette);

    // A single lit edge at the top, like light catching the rim of a pane.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 1.5),
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            accentBright.withValues(alpha: 0.38),
            accentViolet.withValues(alpha: 0.22),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, 1.5)),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A frosted pane. The blur is real: the ambient wash and whatever is behind the panel show
/// through it, softened, while a thin light border and a top highlight define the surface.
///
/// Blur is used for the large structural layers (sidebar, page, player, dialogs), not for every
/// row: a stack of dozens of backdrop filters is expensive and turns the page into soup.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.radius = 24,
    this.blur = 24,
    this.fill,
    this.tint,
    this.borderColor = glassBorder,
    this.shadow = true,
    this.gradient,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final double radius;
  final double blur;
  final Color? fill;
  final Color? tint;
  final Color borderColor;
  final bool shadow;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final rounded = BorderRadius.circular(radius);
    final base = fill ?? glassFillStrong;
    final gradientColors = gradient == null
        ? [base, (tint ?? base).withValues(alpha: base.a * 0.34)]
        : null;

    final pane = ClipRRect(
      borderRadius: rounded,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: rounded,
            border: Border.all(color: borderColor),
            gradient:
                gradient ??
                LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: gradientColors!,
                ),
          ),
          child: CustomPaint(
            painter: const _GlassEdgePainter(),
            // Ink needs a Material of its own above the blurred fill. Without it, a row's
            // ripple is painted on the Scaffold below the BackdropFilter — a faint, clipped-
            // away glow instead of feedback on the glass.
            child: Material(
              type: MaterialType.transparency,
              child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
            ),
          ),
        ),
      ),
    );

    return Container(
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: rounded,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.42),
                  blurRadius: 34,
                  offset: const Offset(0, 18),
                ),
                BoxShadow(
                  color: accent.withValues(alpha: 0.06),
                  blurRadius: 60,
                  spreadRadius: -8,
                ),
              ]
            : null,
      ),
      child: pane,
    );
  }
}

/// A small glass capsule, for chips, pills and floating labels.
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
    this.margin,
    this.blur = 18,
    this.fill,
    this.borderColor = glassBorderSoft,
    this.shadow = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double blur;
  final Color? fill;
  final Color borderColor;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      margin: margin,
      radius: 999,
      blur: blur,
      fill: fill,
      borderColor: borderColor,
      shadow: shadow,
      padding: padding,
      child: child,
    );
  }
}

/// Text filled with the brand gradient. ShaderMask keeps the semantics and the `Text` widget, so
/// a test that looks for the greeting still finds it.
class GradientText extends StatelessWidget {
  const GradientText(
    this.text, {
    super.key,
    this.style,
    this.gradient,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final TextStyle? style;
  final Gradient? gradient;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final shader =
        gradient ??
        const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accentBright, accent, accentViolet],
        );
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => shader.createShader(bounds),
      child: Text(
        text,
        style: (style ?? Theme.of(context).textTheme.displayLarge)?.copyWith(
          color: Colors.white,
        ),
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      ),
    );
  }
}

/// The lit top edge of a pane. A one-pixel gradient line is enough to make glass read as a
/// physical surface; a full gradient border would need non-uniform colours, which rounded
/// corners cannot paint.
class _GlassEdgePainter extends CustomPainter {
  const _GlassEdgePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Rect.fromLTWH(0, 0, size.width, 1.2);
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          Colors.white.withValues(alpha: 0.46),
          Colors.transparent,
        ],
      ).createShader(line);
    canvas.drawRect(line, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A one-pixel light rule that separates two glass areas without drawing a hard line.
class GlassDivider extends StatelessWidget {
  const GlassDivider({
    super.key,
    this.height = 1,
    this.margin = EdgeInsets.zero,
  });

  final double height;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.transparent, glassBorder, Colors.transparent],
        ),
      ),
    );
  }
}
