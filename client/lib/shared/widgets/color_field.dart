import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

/// A colour field: saturation across, brightness down, and a hue strip below it. Three RGB
/// sliders made the user hunt for a tone; this is the usual way to pick one in a gesture,
/// and the app does not need a picker dependency for it.
class ColorField extends StatefulWidget {
  const ColorField({
    super.key,
    required this.color,
    required this.onChanged,
    required this.onChangeEnd,
  });

  /// The picked colour; the field shows where it sits.
  final Color color;

  /// Every move of the pointer. The caller keeps it as a draft.
  final ValueChanged<Color> onChanged;

  /// The pointer is up: the caller can save the draft.
  final VoidCallback onChangeEnd;

  @override
  State<ColorField> createState() => _ColorFieldState();
}

class _ColorFieldState extends State<ColorField> {
  /// HSV is kept here instead of being re-derived from the emitted RGB: black and grey
  /// collapse the hue, and the pointer must find it again on the way back up.
  late HSVColor _hsv = HSVColor.fromColor(widget.color);

  @override
  void didUpdateWidget(covariant ColorField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A colour from outside (the reset) takes over. Our own emission is already in _hsv,
    // even when it is black and its RGB no longer carries the hue.
    if (widget.color != oldWidget.color && _hsv.toColor() != widget.color) {
      _hsv = HSVColor.fromColor(widget.color);
    }
  }

  void _emit(HSVColor hsv) {
    setState(() => _hsv = hsv);
    widget.onChanged(hsv.toColor());
  }

  void _pickField(Offset p, Size size) {
    final s = (p.dx / size.width).clamp(0.0, 1.0);
    final v = 1 - (p.dy / size.height).clamp(0.0, 1.0);
    _emit(HSVColor.fromAHSV(1, _hsv.hue, s, v));
  }

  void _pickHue(Offset p, Size size) {
    final hue = (p.dx / size.width).clamp(0.0, 1.0) * 360;
    _emit(HSVColor.fromAHSV(1, hue, _hsv.saturation, _hsv.value));
  }

  @override
  Widget build(BuildContext context) {
    final hsv = _hsv;
    final hueColor = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 170,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;

              return Semantics(
                label: 'Sättigung und Helligkeit',
                value:
                    '${(hsv.saturation * 100).round()} %, '
                    '${(hsv.value * 100).round()} %',
                increasedValue:
                    '${((hsv.saturation + 0.05).clamp(0.0, 1.0) * 100).round()} %, '
                    '${(hsv.value * 100).round()} %',
                decreasedValue:
                    '${((hsv.saturation - 0.05).clamp(0.0, 1.0) * 100).round()} %, '
                    '${(hsv.value * 100).round()} %',
                onIncrease: () => _emit(
                  HSVColor.fromAHSV(
                    1,
                    hsv.hue,
                    (hsv.saturation + 0.05).clamp(0.0, 1.0),
                    hsv.value,
                  ),
                ),
                onDecrease: () => _emit(
                  HSVColor.fromAHSV(
                    1,
                    hsv.hue,
                    (hsv.saturation - 0.05).clamp(0.0, 1.0),
                    hsv.value,
                  ),
                ),
                // The pointer moves brightness; these actions give the screen reader one.
                customSemanticsActions: {
                  const CustomSemanticsAction(label: 'Heller'): () => _emit(
                    HSVColor.fromAHSV(
                      1,
                      hsv.hue,
                      hsv.saturation,
                      (hsv.value + 0.05).clamp(0.0, 1.0),
                    ),
                  ),
                  const CustomSemanticsAction(label: 'Dunkler'): () => _emit(
                    HSVColor.fromAHSV(
                      1,
                      hsv.hue,
                      hsv.saturation,
                      (hsv.value - 0.05).clamp(0.0, 1.0),
                    ),
                  ),
                },
                child: _DragArea(
                  onDown: (p) => _pickField(p, size),
                  onMove: (p) => _pickField(p, size),
                  onUp: widget.onChangeEnd,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        // Saturation: white on the left to the full hue on the right.
                        Positioned.fill(
                          child: ColoredBox(
                            color: hueColor,
                            child: const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [Colors.white, Colors.transparent],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Brightness: transparent on top to black at the bottom.
                        const Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Colors.black],
                              ),
                            ),
                          ),
                        ),
                        _Thumb(
                          left: size.width * hsv.saturation,
                          top: size.height * (1 - hsv.value),
                          color: widget.color,
                          size: size,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 18,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;

              return Semantics(
                label: 'Farbton',
                value: '${hsv.hue.round()}°',
                increasedValue: '${((hsv.hue + 10) % 360).round()}°',
                decreasedValue: '${((hsv.hue - 10) % 360).round()}°',
                onIncrease: () => _pickHue(
                  Offset(size.width * ((hsv.hue + 10) % 360) / 360, 0),
                  size,
                ),
                onDecrease: () => _pickHue(
                  Offset(size.width * ((hsv.hue - 10) % 360) / 360, 0),
                  size,
                ),
                child: _DragArea(
                  onDown: (p) => _pickHue(p, size),
                  onMove: (p) => _pickHue(p, size),
                  onUp: widget.onChangeEnd,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(9),
                            gradient: const LinearGradient(
                              colors: [
                                Color(0xFFFF0000),
                                Color(0xFFFFFF00),
                                Color(0xFF00FF00),
                                Color(0xFF00FFFF),
                                Color(0xFF0000FF),
                                Color(0xFFFF00FF),
                                Color(0xFFFF0000),
                              ],
                            ),
                          ),
                        ),
                      ),
                      _Thumb(
                        left: size.width * hsv.hue / 360,
                        top: size.height / 2,
                        color: widget.color,
                        size: size,
                        diameter: 16,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The dot that shows where the current colour sits. Positioned by its centre and kept
/// inside the box, so the ring stays visible at the edges.
class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.left,
    required this.top,
    required this.color,
    required this.size,
    this.diameter = 18,
  });

  final double left;
  final double top;
  final Color color;
  final Size size;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final radius = diameter / 2;
    return Positioned(
      left: left.clamp(radius, size.width - radius) - radius,
      top: top.clamp(radius, size.height - radius) - radius,
      child: IgnorePointer(
        child: Container(
          width: diameter,
          height: diameter,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
          ),
        ),
      ),
    );
  }
}

/// Pointer handling that beats the page's scroll view: a vertical drag inside the field
/// would otherwise scroll instead of picking.
class _DragArea extends StatelessWidget {
  const _DragArea({
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.child,
  });

  final ValueChanged<Offset> onDown;
  final ValueChanged<Offset> onMove;
  final VoidCallback onUp;
  final Widget child;

  /// One factory for every build: a fresh one would swap the recognizer under a running
  /// drag, and the raw pointer events that follow would reach a disposed listener.
  static final _gestures = <Type, GestureRecognizerFactory>{
    EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
      EagerGestureRecognizer.new,
      (_) {},
    ),
  };

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      gestures: _gestures,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) => onDown(event.localPosition),
        onPointerMove: (event) => onMove(event.localPosition),
        onPointerUp: (_) => onUp(),
        onPointerCancel: (_) => onUp(),
        child: child,
      ),
    );
  }
}
