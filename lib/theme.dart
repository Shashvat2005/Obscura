import 'package:flutter/material.dart';

/// Colours that Material's ColorScheme has no good slot for.
class ObscuraColors extends ThemeExtension<ObscuraColors> {
  final Color sidebar;
  final Color line;
  final Color muted;
  final Color hover;
  final Color selected;

  const ObscuraColors({
    required this.sidebar,
    required this.line,
    required this.muted,
    required this.hover,
    required this.selected,
  });

  static const light = ObscuraColors(
    sidebar: Color(0xFFECF0EF),
    line: Color(0xFFD9E0DE),
    muted: Color(0xFF586764),
    hover: Color(0xFFE2E8E6),
    selected: Color(0xFFD3E6E2),
  );

  static const dark = ObscuraColors(
    sidebar: Color(0xFF0E1312),
    line: Color(0xFF2A3432),
    muted: Color(0xFF9AAAA6),
    hover: Color(0xFF1C2523),
    selected: Color(0xFF1D3733),
  );

  static ObscuraColors of(BuildContext context) =>
      Theme.of(context).extension<ObscuraColors>()!;

  @override
  ObscuraColors copyWith() => this;

  @override
  ObscuraColors lerp(ObscuraColors? other, double t) {
    if (other == null) return this;
    return ObscuraColors(
      sidebar: Color.lerp(sidebar, other.sidebar, t)!,
      line: Color.lerp(line, other.line, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      selected: Color.lerp(selected, other.selected, t)!,
    );
  }
}

ThemeData buildObscuraTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final extra = dark ? ObscuraColors.dark : ObscuraColors.light;
  final ink = dark ? const Color(0xFFE6EDEB) : const Color(0xFF16211F);

  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF00796B),
    brightness: brightness,
  ).copyWith(
    primary: dark ? const Color(0xFF62CDBC) : const Color(0xFF00695C),
    onPrimary: dark ? const Color(0xFF05201C) : Colors.white,
    surface: dark ? const Color(0xFF141A19) : const Color(0xFFF9FBFA),
    onSurface: ink,
    onSurfaceVariant: extra.muted,
    outline: extra.muted,
    outlineVariant: extra.line,
    error: dark ? const Color(0xFFFF9C8F) : const Color(0xFFB3261E),
  );

  final radius = BorderRadius.circular(8);
  final buttonShape = RoundedRectangleBorder(borderRadius: radius);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 12);
  // Start from the platform's own text theme so buttons use the system font.
  final base = ThemeData(brightness: brightness)
      .textTheme
      .apply(bodyColor: ink, displayColor: ink);
  final text = base.copyWith(
    titleMedium: base.titleMedium!.copyWith(letterSpacing: 0),
    bodyLarge: base.bodyLarge!.copyWith(letterSpacing: 0),
    bodyMedium: base.bodyMedium!.copyWith(letterSpacing: 0),
    bodySmall: base.bodySmall!.copyWith(letterSpacing: 0),
    labelLarge: base.labelLarge!.copyWith(letterSpacing: 0),
  );
  final buttonText = text.labelLarge!
      .copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: null);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.compact,
    splashFactory: NoSplash.splashFactory,
    extensions: [extra],
    dividerTheme: DividerThemeData(color: extra.line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 56,
      centerTitle: false,
      titleTextStyle:
          text.titleMedium!.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      shape: Border(bottom: BorderSide(color: extra.line)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          shape: buttonShape, padding: buttonPadding, textStyle: buttonText),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: extra.line),
        shape: buttonShape,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
          shape: buttonShape, padding: buttonPadding, textStyle: buttonText),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF1C2422) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titleTextStyle:
          text.titleMedium!.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      contentTextStyle: text.bodyMedium!.copyWith(fontSize: 14, height: 1.45),
      actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      hintStyle: TextStyle(color: extra.muted, fontSize: 14),
      border: OutlineInputBorder(borderRadius: radius),
      enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: extra.muted.withValues(alpha: .6))),
      focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.primary, width: 2)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 360,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    tooltipTheme:
        const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
  );
}
