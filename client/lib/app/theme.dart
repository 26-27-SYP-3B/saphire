import 'package:flutter/material.dart';

/// Saphire's glass palette: deep ink, electric azure, and a cold cyan light. The names are the
/// ones the app already used, so a screen keeps asking the theme for a colour instead of mixing
/// its own. The glass tokens are the translucent layers the panels are built from.
const canvas = Color(0xFF030711);
const fieldBackground = Color(0xFF0A1428);
const elevated = Color(0xFF101D36);
const hover = Color(0xFF172A4A);
const hairline = Color(0xFF23395C);
const accent = Color(0xFF4F7CFF);
const accentBright = Color(0xFF63E6FF);
const accentViolet = Color(0xFFA78BFA);

/// The fill for a button that carries white text. It is one step deeper than [accent] so the
/// label clears WCAG AA; the brighter accent stays on borders, icons and glows.
const buttonAccent = Color(0xFF2F55C8);
const accentIndigo = Color(0xFF3F4FB0);
const accentPlum = Color(0xFF5B3F9E);
const bodyText = Color(0xFFF3F7FF);
const mutedText = Color(0xFF93A6C4);
const errorText = Color(0xFFFF7A8A);

/// The translucent layers every glass panel is made from. A fill is white at a low alpha so the
/// ambient background shows through it; a border is the thin light edge that makes glass read as
/// a surface instead of a flat block.
const glassFill = Color(0x1AFFFFFF);
const glassFillStrong = Color(0x2BFFFFFF);
const glassBorder = Color(0x40FFFFFF);
const glassBorderSoft = Color(0x24FFFFFF);

/// The ambient wash behind the app. It is darker than the glass, so a panel has something to
/// blur and a border has something to catch.
const ambientTop = Color(0xFF081731);
const ambientBottom = Color(0xFF030711);

/// The player keeps the same family as the page, one layer stronger, because it floats over the
/// content while a song plays.
const playerCard = Color(0xE60A1428);
const playerCardBorder = glassBorder;
const playerAccent = accentBright;
const playerBarMuted = Color(0xFF2C4166);

ThemeData buildTheme() {
  final colorScheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: accent,
        onPrimary: Colors.white,
        secondary: accentBright,
        onSecondary: const Color(0xFF041018),
        secondaryContainer: buttonAccent,
        onSecondaryContainer: Colors.white,
        tertiary: accentViolet,
        onTertiary: const Color(0xFF110A24),
        surface: canvas,
        onSurface: bodyText,
        onSurfaceVariant: mutedText,
        surfaceContainer: fieldBackground,
        surfaceContainerHigh: elevated,
        outline: glassBorder,
        outlineVariant: glassBorderSoft,
        shadow: Colors.black,
        error: errorText,
        onError: const Color(0xFF2A050A),
      );

  const inputRadius = BorderRadius.all(Radius.circular(16));
  const buttonShape = StadiumBorder();

  final inputBorder = OutlineInputBorder(
    borderRadius: inputRadius,
    borderSide: const BorderSide(color: glassBorder),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    // Every route is drawn on the ambient background from app.dart. A Scaffold that painted its
    // own canvas would hide the light the glass is there to catch.
    scaffoldBackgroundColor: Colors.transparent,
    // The system font with tight display weights is the closest to a bespoke music-app face that
    // needs no asset. The letter spacing is what makes a heading read as a masthead rather than
    // body copy.
    textTheme: (const TextTheme(
      displayLarge: TextStyle(
        fontSize: 40,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.6,
        height: 1.08,
      ),
      displaySmall: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.1,
        height: 1.12,
      ),
      headlineMedium: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.7,
        height: 1.18,
      ),
      titleLarge: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        height: 1.25,
      ),
      titleMedium: TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        height: 1.3,
      ),
      labelLarge: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
      bodyMedium: TextStyle(fontSize: 14.5, height: 1.5),
      bodySmall: TextStyle(fontSize: 12.5, height: 1.4),
      labelSmall: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
    )).apply(bodyColor: bodyText, displayColor: bodyText),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: glassFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: const BorderSide(color: accentBright, width: 1.2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: const BorderSide(color: errorText),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: const BorderSide(color: errorText, width: 1.2),
      ),
      labelStyle: const TextStyle(color: mutedText),
      hintStyle: const TextStyle(color: mutedText),
      prefixIconColor: mutedText,
      suffixIconColor: mutedText,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            backgroundColor: buttonAccent,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 46),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
            shape: buttonShape,
            textStyle: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
          ).copyWith(
            side: const WidgetStatePropertyAll(BorderSide(color: glassBorder)),
            overlayColor: WidgetStatePropertyAll(
              Colors.white.withValues(alpha: 0.16),
            ),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: bodyText,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        side: const BorderSide(color: glassBorder),
        shape: buttonShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accentBright,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: bodyText,
        highlightColor: Colors.white.withValues(alpha: 0.08),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: glassFill,
      selectedColor: accent.withValues(alpha: 0.3),
      disabledColor: glassFill,
      side: const BorderSide(color: glassBorderSoft),
      labelStyle: const TextStyle(color: bodyText, fontWeight: FontWeight.w600),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w700,
      ),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      // A checkmark is what makes the library's view switch readable when the fill is only a
      // translucent tint over the ambient wash.
      showCheckmark: true,
      checkmarkColor: Colors.white,
    ),
    dividerTheme: const DividerThemeData(
      color: glassBorderSoft,
      thickness: 1,
      space: 1,
    ),
    iconTheme: const IconThemeData(color: bodyText),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: elevated.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: glassBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      textStyle: const TextStyle(color: bodyText, fontSize: 12),
      waitDuration: const Duration(milliseconds: 450),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: elevated.withValues(alpha: 0.97),
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: glassBorder),
      ),
      textStyle: const TextStyle(color: bodyText, fontSize: 14),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: elevated.withValues(alpha: 0.98),
      modalBackgroundColor: elevated.withValues(alpha: 0.98),
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Colors.black.withValues(alpha: 0.58),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        side: BorderSide(color: glassBorderSoft),
      ),
      showDragHandle: true,
      dragHandleColor: glassBorder,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: elevated.withValues(alpha: 0.98),
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: glassBorder),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: elevated.withValues(alpha: 0.98),
      contentTextStyle: const TextStyle(color: bodyText),
      actionTextColor: accentBright,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: glassBorder),
      ),
    ),
    listTileTheme: ListTileThemeData(
      textColor: bodyText,
      iconColor: mutedText,
      selectedColor: accentBright,
      selectedTileColor: accent.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: accentBright,
      linearTrackColor: glassBorderSoft,
      circularTrackColor: glassBorderSoft,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accentBright,
      inactiveTrackColor: playerBarMuted,
      thumbColor: bodyText,
      overlayColor: accent.withValues(alpha: 0.14),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: bodyText,
      unselectedLabelColor: mutedText,
      indicatorColor: accentBright,
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.tab,
      labelStyle: TextStyle(fontWeight: FontWeight.w700),
      unselectedLabelStyle: TextStyle(fontWeight: FontWeight.w600),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(glassBorder),
      radius: const Radius.circular(999),
      thickness: const WidgetStatePropertyAll(5),
    ),
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
  );
}
