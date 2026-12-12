import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The house terracotta. A saved accent replaces it; null in the settings means this value.
const houseAccent = Color(0xFFD97757);

/// The dreamUI palette: warm paper, ink, and one terracotta accent. The names are the tokens
/// from the house style; every widget reads them from [DreamTokens] so light and dark stay in
/// step.
class DreamTokens extends ThemeExtension<DreamTokens> {
  const DreamTokens({
    required this.bg,
    required this.bgSubtle,
    required this.bgRaised,
    required this.bgHover,
    required this.surface,
    required this.text,
    required this.textMuted,
    required this.border,
    required this.accent,
    required this.accentHover,
    required this.accentButton,
    required this.accentText,
    required this.onAccent,
    required this.success,
    required this.warning,
    required this.danger,
    required this.shadowSoft,
    required this.shadowPop,
  });

  final Color bg;
  final Color bgSubtle;
  final Color bgRaised;
  final Color bgHover;
  final Color surface;
  final Color text;
  final Color textMuted;
  final Color border;
  final Color accent;
  final Color accentHover;

  /// The terracotta used behind white text on a filled button. It is a little deeper than
  /// [accent] so the label clears AA contrast.
  final Color accentButton;

  /// The colour of everything that can be pressed: buttons, icon buttons, chips, clickable
  /// rows. It is deeper than [accent] so a small label still clears AA on the paper. Nothing
  /// that is not pressable uses it, which is what makes "can I click this?" answerable by
  /// colour alone (user story 69); a filled primary button keeps its accent fill and white
  /// label, which reads as the pressed-stronger variant of the same colour.
  final Color accentText;
  final Color onAccent;
  final Color success;
  final Color warning;
  final Color danger;
  final Color shadowSoft;
  final Color shadowPop;

  static const light = DreamTokens(
    bg: Color(0xFFFAF9F5),
    bgSubtle: Color(0xFFF5F4EE),
    bgRaised: Color(0xFFF0EEE6),
    bgHover: Color(0xFFEFEDE4),
    surface: Color(0xFFFFFFFF),
    text: Color(0xFF1F1E1D),
    textMuted: Color(0xFF73726C),
    border: Color(0xFFE8E6DC),
    accent: houseAccent,
    accentHover: Color(0xFFC6613F),
    accentButton: Color(0xFFB85C3F),
    accentText: Color(0xFFA84A2E),
    onAccent: Colors.white,
    success: Color(0xFF4F7A5A),
    warning: Color(0xFFB7791F),
    danger: Color(0xFFB9402F),
    shadowSoft: Color(0x0F000000),
    shadowPop: Color(0x1A000000),
  );

  static const dark = DreamTokens(
    bg: Color(0xFF262624),
    bgSubtle: Color(0xFF1F1E1D),
    bgRaised: Color(0xFF30302E),
    bgHover: Color(0xFF2E2E2B),
    surface: Color(0xFF30302E),
    text: Color(0xFFECEBE4),
    textMuted: Color(0xFF9C9A92),
    border: Color(0xFF3A3A37),
    accent: houseAccent,
    accentHover: Color(0xFFE08A6A),
    accentButton: Color(0xFFB85C3F),
    accentText: Color(0xFFE08A6A),
    onAccent: Colors.white,
    success: Color(0xFF7FB48B),
    warning: Color(0xFFD9A441),
    danger: Color(0xFFE5766A),
    shadowSoft: Color(0x1F000000),
    shadowPop: Color(0x38000000),
  );

  /// The palette with [accent] in place of the house terracotta. The action colours are
  /// derived rather than taken from the picker: a label and a filled button need 4.5:1, and
  /// no arbitrary RGB guarantees that (user story 78). The house accent returns the hand
  /// tuned palette unchanged.
  static DreamTokens withAccent(Brightness brightness, Color accent) {
    final base = brightness == Brightness.dark ? dark : light;
    if (accent == base.accent) return base;
    final button = _buttonFill(accent, base);
    return base.copyWith(
      accent: accent,
      accentHover: Color.lerp(
        accent,
        brightness == Brightness.dark ? Colors.white : Colors.black,
        0.12,
      ),
      accentButton: button,
      // A white label unless the fill is too light for one; the ink the search accepted.
      onAccent: contrastRatio(Colors.white, button) >= 4.5
          ? Colors.white
          : light.text,
      accentText: _readable(accent, [
        base.bg,
        base.bgSubtle,
        base.bgRaised,
        base.bgHover,
        base.surface,
      ], 4.5),
    );
  }

  static DreamTokens of(BuildContext context) =>
      Theme.of(context).extension<DreamTokens>() ?? light;

  @override
  DreamTokens copyWith({
    Color? bg,
    Color? bgSubtle,
    Color? bgRaised,
    Color? bgHover,
    Color? surface,
    Color? text,
    Color? textMuted,
    Color? border,
    Color? accent,
    Color? accentHover,
    Color? accentButton,
    Color? accentText,
    Color? onAccent,
    Color? success,
    Color? warning,
    Color? danger,
    Color? shadowSoft,
    Color? shadowPop,
  }) {
    return DreamTokens(
      bg: bg ?? this.bg,
      bgSubtle: bgSubtle ?? this.bgSubtle,
      bgRaised: bgRaised ?? this.bgRaised,
      bgHover: bgHover ?? this.bgHover,
      surface: surface ?? this.surface,
      text: text ?? this.text,
      textMuted: textMuted ?? this.textMuted,
      border: border ?? this.border,
      accent: accent ?? this.accent,
      accentHover: accentHover ?? this.accentHover,
      accentButton: accentButton ?? this.accentButton,
      accentText: accentText ?? this.accentText,
      onAccent: onAccent ?? this.onAccent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      shadowSoft: shadowSoft ?? this.shadowSoft,
      shadowPop: shadowPop ?? this.shadowPop,
    );
  }

  @override
  DreamTokens lerp(covariant DreamTokens? other, double t) {
    if (other == null) return this;
    return DreamTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      bgSubtle: Color.lerp(bgSubtle, other.bgSubtle, t)!,
      bgRaised: Color.lerp(bgRaised, other.bgRaised, t)!,
      bgHover: Color.lerp(bgHover, other.bgHover, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentHover: Color.lerp(accentHover, other.accentHover, t)!,
      accentButton: Color.lerp(accentButton, other.accentButton, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      shadowSoft: Color.lerp(shadowSoft, other.shadowSoft, t)!,
      shadowPop: Color.lerp(shadowPop, other.shadowPop, t)!,
    );
  }
}

/// The WCAG relative luminance of [color], used to decide whether a label stays readable.
double _luminance(Color color) {
  double channel(double value) => value <= 0.03928
      ? value / 12.92
      : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) +
      0.7152 * channel(color.g) +
      0.0722 * channel(color.b);
}

/// The WCAG contrast ratio of two colours: 1 for the same colour, 21 for black on white.
/// 4.5 is the AA threshold for normal text, 3 for graphics and large text.
double contrastRatio(Color a, Color b) {
  final first = _luminance(a);
  final second = _luminance(b);
  final lighter = math.max(first, second);
  final darker = math.min(first, second);
  return (lighter + 0.05) / (darker + 0.05);
}

/// [color] moved towards black or white until it reaches [min] against every surface it
/// can sit on. A colour with no contrast left has nowhere to go; 32 steps of 10 % are
/// always enough to get there.
Color _readable(Color color, List<Color> surfaces, double min) {
  bool fits(Color candidate) =>
      surfaces.every((surface) => contrastRatio(candidate, surface) >= min);
  // The darker end, unless the surfaces are so dark that only white can carry text.
  final towards =
      surfaces.every((surface) => contrastRatio(Colors.black, surface) >= min)
      ? Colors.black
      : Colors.white;
  var result = color;
  for (var i = 0; i < 32 && !fits(result); i++) {
    result = Color.lerp(result, towards, 0.1)!;
  }
  return result;
}

/// A filled button has to stand out from the page (3:1) and carry a label (4.5:1). For
/// some picks no tone near the accent clears both, so the search walks outwards from the
/// accent and takes the first tone that does.
Color _buttonFill(Color accent, DreamTokens base) {
  bool fits(Color candidate) =>
      contrastRatio(candidate, base.bg) >= 3 &&
      (contrastRatio(Colors.white, candidate) >= 4.5 ||
          contrastRatio(DreamTokens.light.text, candidate) >= 4.5);
  var result = accent;
  for (var step = 1; step <= 32 && !fits(result); step++) {
    for (final towards in [Colors.black, Colors.white]) {
      result = Color.lerp(accent, towards, math.min(step * 0.1, 1))!;
      if (fits(result)) return result;
    }
  }
  return result;
}

/// The ink of every pressable control: the accent colour while it can be pressed, muted when
/// it cannot. User story 69 asks that all pressable things share one colour, so that rule
/// lives here once instead of being repeated (and drifted apart) in each page.
///
/// The colour does not change on hover. The brighter [DreamTokens.accent] looks livelier but
/// only reaches 2.96:1 on the paper, so a hovered label would become harder to read exactly
/// when the pointer is on it; the hover signal is [_actionWash] instead.
WidgetStateProperty<Color?> _actionInk(DreamTokens t) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return t.textMuted.withValues(alpha: 0.45);
      }
      return t.accentText;
    });

/// The wash under a hovered or pressed control. It is the same accent at low alpha, so a
/// hover is visible on the paper and on a card without introducing a second colour, and it
/// leaves the label's contrast alone.
WidgetStateProperty<Color?> _actionWash(DreamTokens t) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return null;
      if (states.contains(WidgetState.pressed)) {
        return t.accentText.withValues(alpha: 0.20);
      }
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return t.accentText.withValues(alpha: 0.12);
      }
      return null;
    });

ThemeData buildTheme([
  Brightness brightness = Brightness.light,
  Color accent = houseAccent,
]) {
  final t = DreamTokens.withAccent(brightness, accent);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: t.accent,
    // The caret and any standard widget painting text on `primary` need a label tone that
    // survives a pale pick; the derived fill is not what primary is drawn as.
    onPrimary: contrastRatio(Colors.white, t.accent) >= 4.5
        ? Colors.white
        : DreamTokens.light.text,
    primaryContainer: t.bgRaised,
    onPrimaryContainer: t.text,
    secondary: t.accentHover,
    onSecondary: t.onAccent,
    secondaryContainer: t.bgRaised,
    onSecondaryContainer: t.text,
    tertiary: t.accent,
    onTertiary: t.onAccent,
    error: t.danger,
    onError: t.onAccent,
    surface: t.bg,
    onSurface: t.text,
    onSurfaceVariant: t.textMuted,
    surfaceContainerLowest: t.bg,
    surfaceContainerLow: t.bgSubtle,
    surfaceContainer: t.bgRaised,
    surfaceContainerHigh: t.bgHover,
    surfaceContainerHighest: t.bgHover,
    outline: t.border,
    outlineVariant: t.border,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: t.text,
    onInverseSurface: t.bg,
    inversePrimary: t.accent,
  );

  const serif = TextStyle(
    fontFamily: 'SourceSerif4',
    fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
  );

  final textTheme = TextTheme(
    displayLarge: serif.copyWith(
      fontSize: 40,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.6,
      height: 1.18,
    ),
    displaySmall: serif.copyWith(
      fontSize: 32,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.4,
      height: 1.2,
    ),
    headlineMedium: serif.copyWith(
      fontSize: 24,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      height: 1.25,
    ),
    titleLarge: const TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      height: 1.35,
    ),
    titleMedium: const TextStyle(
      fontSize: 15.5,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
    labelLarge: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    bodyLarge: const TextStyle(fontSize: 16, height: 1.6),
    bodyMedium: const TextStyle(fontSize: 15, height: 1.6),
    bodySmall: const TextStyle(fontSize: 13, height: 1.5),
    labelSmall: const TextStyle(fontSize: 12, height: 1.4),
  ).apply(bodyColor: t.text, displayColor: t.text);

  const inputRadius = BorderRadius.all(Radius.circular(12));
  const buttonRadius = BorderRadius.all(Radius.circular(10));
  final inputBorder = OutlineInputBorder(
    borderRadius: inputRadius,
    borderSide: BorderSide(color: t.border),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: t.bg,
    canvasColor: t.surface,
    extensions: [t],
    textTheme: textTheme,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: t.accentText, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: t.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: t.danger, width: 1.5),
      ),
      labelStyle: TextStyle(color: t.textMuted),
      hintStyle: TextStyle(color: t.textMuted),
      prefixIconColor: t.textMuted,
      suffixIconColor: t.textMuted,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            backgroundColor: t.accentButton,
            foregroundColor: t.onAccent,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            elevation: 0,
            shape: const RoundedRectangleBorder(borderRadius: buttonRadius),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ).copyWith(
            // The fill is the strongest "press me" signal there is, so it keeps the accent.
            // The wash goes away from the label: darkening a fill under a white label raises
            // its contrast, lightening a fill under an ink label does the same.
            overlayColor: WidgetStateProperty.resolveWith((states) {
              final wash = _luminance(t.onAccent) > 0.5
                  ? Colors.black
                  : Colors.white;
              if (states.contains(WidgetState.pressed)) {
                return wash.withValues(alpha: 0.18);
              }
              if (states.contains(WidgetState.hovered)) {
                return wash.withValues(alpha: 0.10);
              }
              return null;
            }),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        side: BorderSide(color: t.border),
        shape: const RoundedRectangleBorder(borderRadius: buttonRadius),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ).copyWith(foregroundColor: _actionInk(t), overlayColor: _actionWash(t)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        shape: const RoundedRectangleBorder(borderRadius: buttonRadius),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ).copyWith(foregroundColor: _actionInk(t), overlayColor: _actionWash(t)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: _actionInk(t),
        overlayColor: _actionWash(t),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: t.bgRaised,
      selectedColor: t.accentButton,
      disabledColor: t.bgRaised,
      side: BorderSide(color: t.border),
      // A selected chip is filled with the accent, so its label has to flip to the on-accent
      // ink; an unselected one is a pressable filter, so it carries the same action ink as
      // every other control.
      labelStyle: TextStyle(
        color: WidgetStateColor.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? t.onAccent : t.accentText,
        ),
        fontWeight: FontWeight.w500,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      showCheckmark: true,
      checkmarkColor: t.onAccent,
    ),
    dividerTheme: DividerThemeData(color: t.border, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: t.text),
    listTileTheme: ListTileThemeData(
      textColor: t.text,
      iconColor: t.textMuted,
      selectedColor: t.accentText,
      selectedTileColor: t.bgRaised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.border),
        boxShadow: [BoxShadow(color: t.shadowPop, blurRadius: 12)],
      ),
      textStyle: TextStyle(color: t.text, fontSize: 12),
      waitDuration: const Duration(milliseconds: 450),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: t.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shadowColor: t.shadowPop,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: t.border),
      ),
      textStyle: TextStyle(color: t.text, fontSize: 15),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.surface,
      modalBackgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Colors.black.withValues(alpha: 0.35),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      showDragHandle: false,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shadowColor: t.shadowPop,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: t.border),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: t.surface,
      contentTextStyle: TextStyle(color: t.text),
      actionTextColor: t.accentText,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: t.border),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      // Thin graphics get the derived tone: a pale pick would vanish on the paper.
      color: t.accentText,
      linearTrackColor: t.border,
      circularTrackColor: t.border,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: t.accentText,
      inactiveTrackColor: t.border,
      thumbColor: t.accentText,
      overlayColor: t.accentText.withValues(alpha: 0.12),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: t.accentText,
      selectionHandleColor: t.accentText,
      selectionColor: t.accent.withValues(alpha: 0.3),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: t.text,
      unselectedLabelColor: t.textMuted,
      indicatorColor: t.accentText,
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.tab,
      labelStyle: const TextStyle(fontWeight: FontWeight.w600),
      unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(t.border),
      radius: const Radius.circular(8),
      thickness: const WidgetStatePropertyAll(5),
    ),
    visualDensity: VisualDensity.standard,
  );
}
