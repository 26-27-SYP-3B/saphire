import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saphire_client/app/theme.dart';

/// User story 69: everything that can be pressed carries one colour, what cannot be pressed
/// carries another, and hovering a control changes how it looks. The rule lives in the theme,
/// so the test reads the theme instead of every page's widget tree.
void main() {
  for (final (name, brightness, tokens) in [
    ('light', Brightness.light, DreamTokens.light),
    ('dark', Brightness.dark, DreamTokens.dark),
  ]) {
    group('$name theme', () {
      final theme = buildTheme(brightness);
      final action = tokens.accentText;

      Color? ink(ButtonStyle? style, [Set<WidgetState> states = const {}]) =>
          style?.foregroundColor?.resolve(states);

      test('every pressable control is painted in the action colour', () {
        expect(ink(theme.iconButtonTheme.style), action);
        expect(ink(theme.textButtonTheme.style), action);
        expect(ink(theme.outlinedButtonTheme.style), action);
        expect(
          (theme.chipTheme.labelStyle!.color! as WidgetStateColor).resolve({}),
          action,
        );
      });

      test('text that is not pressable is painted in the text colour', () {
        for (final style in [
          theme.textTheme.bodyMedium,
          theme.textTheme.bodySmall,
          theme.textTheme.titleLarge,
          theme.textTheme.displayLarge,
        ]) {
          expect(style?.color, tokens.text);
          expect(style?.color, isNot(action));
        }
      });

      test('hovering a control changes it without dimming the label', () {
        for (final style in [
          theme.iconButtonTheme.style!,
          theme.textButtonTheme.style!,
          theme.outlinedButtonTheme.style!,
        ]) {
          // The ink stays the readable action colour in every enabled state: a brighter
          // accent on hover would drop the label to 2.96:1 on the paper.
          for (final states in [
            <WidgetState>{},
            {WidgetState.hovered},
            {WidgetState.pressed},
            {WidgetState.focused},
          ]) {
            expect(style.foregroundColor!.resolve(states), action);
          }
          // The wash is the visible part of a hover, for both states.
          expect(style.overlayColor!.resolve({WidgetState.hovered}), isNotNull);
          expect(
            style.overlayColor!.resolve({WidgetState.hovered}),
            isNot(style.overlayColor!.resolve({})),
          );
          expect(style.overlayColor!.resolve({WidgetState.pressed}), isNotNull);
        }
      });

      test('the action colour is readable on every surface it sits on', () {
        // The labels of TextButton and OutlinedButton are 15 px, so AA wants 4.5:1.
        for (final surface in [
          tokens.bg,
          tokens.bgSubtle,
          tokens.bgRaised,
          tokens.surface,
        ]) {
          expect(
            _contrast(action, surface),
            greaterThanOrEqualTo(4.5),
            reason: 'action ink on $surface',
          );
        }
      });

      test('a control that cannot be pressed is muted, not accent', () {
        final disabled = ink(theme.iconButtonTheme.style, {
          WidgetState.disabled,
        });
        expect(disabled, isNot(action));
        expect(disabled, isNot(ink(theme.iconButtonTheme.style)));
      });

      test('the primary button keeps the accent fill and the white label', () {
        final style = theme.filledButtonTheme.style!;
        expect(style.backgroundColor!.resolve({}), tokens.accentButton);
        expect(style.foregroundColor!.resolve({}), tokens.onAccent);
      });

      test('the filled button label stays readable while it is hovered', () {
        final style = theme.filledButtonTheme.style!;
        final fill = style.backgroundColor!.resolve({})!;
        final hovered = Color.alphaBlend(
          style.overlayColor!.resolve({WidgetState.hovered})!,
          fill,
        );

        expect(_contrast(tokens.onAccent, fill), greaterThanOrEqualTo(4.5));
        // A wash that lightens the fill would lower the white label's contrast, so the hover
        // must not make the label harder to read than the resting state.
        expect(
          _contrast(tokens.onAccent, hovered),
          greaterThanOrEqualTo(_contrast(tokens.onAccent, fill)),
        );
      });
    });
  }

  // Story 78: any RGB may become the accent, so the theme derives the readable tones
  // instead of trusting the picker.
  group('an accent the user picked', () {
    const accents = [
      Color(0xFFFFE066), // pale yellow: a white label would vanish
      Color(0xFF00A0FF), // mid blue
      Color(0xFF101820), // near black
      Color(0xFFE040A0), // magenta
      Color(0xFFFFFFFF), // the corner of the colour field
      Color(0xFF000000),
      Color(0xFF808080), // grey carries no hue
    ];
    const modes = [('light', Brightness.light), ('dark', Brightness.dark)];

    for (final (mode, brightness) in modes) {
      for (final accent in accents) {
        test('$mode ${accent.toARGB32().toRadixString(16)} stays readable', () {
          final tokens = DreamTokens.withAccent(brightness, accent);

          // The picked colour is the accent; the tones that carry text and labels are
          // derived from it.
          expect(tokens.accent, accent);
          for (final surface in [
            tokens.bg,
            tokens.bgSubtle,
            tokens.bgRaised,
            tokens.surface,
          ]) {
            expect(
              _contrast(tokens.accentText, surface),
              greaterThanOrEqualTo(4.5),
              reason: 'action ink on $surface',
            );
          }
          expect(
            _contrast(tokens.onAccent, tokens.accentButton),
            greaterThanOrEqualTo(4.5),
          );
          // The fill is the "press me" signal, so it must stand out from the page too.
          expect(
            _contrast(tokens.accentButton, tokens.bg),
            greaterThanOrEqualTo(3),
            reason: 'the filled button stands out from the page',
          );
        });
      }
    }

    // The settings page warns with the same number the theme derives by.
    test('the public contrast is the WCAG ratio', () {
      expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
      expect(
        contrastRatio(const Color(0xFFD97757), const Color(0xFFFAF9F5)),
        closeTo(
          _contrast(const Color(0xFFD97757), const Color(0xFFFAF9F5)),
          1e-9,
        ),
      );
    });
  });
}

/// WCAG relative luminance, used to keep the action colour readable.
double _luminance(Color color) {
  double channel(double value) => value <= 0.03928
      ? value / 12.92
      : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) +
      0.7152 * channel(color.g) +
      0.0722 * channel(color.b);
}

double _contrast(Color a, Color b) {
  final first = _luminance(a);
  final second = _luminance(b);
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}
