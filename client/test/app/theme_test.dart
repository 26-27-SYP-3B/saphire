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

      test('hovering a control changes it visibly', () {
        for (final style in [
          theme.iconButtonTheme.style!,
          theme.textButtonTheme.style!,
          theme.outlinedButtonTheme.style!,
        ]) {
          // A different ink ...
          expect(
            style.foregroundColor!.resolve({WidgetState.hovered}),
            isNot(action),
          );
          // ... and a wash under it, which is what makes the change readable on a phone-sized
          // icon and not only on a big button.
          expect(style.overlayColor!.resolve({WidgetState.hovered}), isNotNull);
          expect(
            style.overlayColor!.resolve({WidgetState.hovered}),
            isNot(style.overlayColor!.resolve({})),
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
    });
  }
}
