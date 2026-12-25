import 'package:material_ui/material_ui.dart';

/// Spacing, in steps of four.
abstract final class Gap {
  static const double xs = 4, s = 8, m = 12, l = 16, xl = 24, xxl = 32;
}

abstract final class Corner {
  static const double s = 8, m = 14, l = 22, dock = 28;
}

abstract final class Motion {
  static const quick = Duration(milliseconds: 180);
  static const morph = Duration(milliseconds: 260);
  static const curve = Curves.easeOutCubic;
}

/// Width from which there is room for every button, and options open at theirs instead of coming up from the bottom.
const double kRoomy = 600;

/// Width from which side content sits beside the page instead of over it.
const double kWide = 840;
const double kDockHeight = 60;

extension Layout on BuildContext {
  bool get isRoomy => MediaQuery.sizeOf(this).width >= kRoomy;
  bool get isWide => MediaQuery.sizeOf(this).width >= kWide;

  /// Whether there is width to spare but hardly any height, as on a phone on its side.
  bool get isLow => MediaQuery.heightOf(this) < 480 && isRoomy;

  /// Whether a keyboard leaves room for only a few lines, as it does on a phone on its side.
  bool get isCramped {
    final keyboard = MediaQuery.viewInsetsOf(this).bottom;
    return keyboard > 0 && MediaQuery.sizeOf(this).height - keyboard < 320;
  }

  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Palette get palette => Theme.of(this).extension<Palette>()!;
  TextTheme get text => Theme.of(this).textTheme;
  ColorScheme get colors => Theme.of(this).colorScheme;
}

/// Colours that Material's scheme has no name for.
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.river,
    required this.roe,
    required this.roeText,
    required this.desk,
    required this.raised,
    required this.hairline,
    required this.quiet,
    required this.good,
  });

  static const light = Palette(
    river: Color(0xFF0B5561),
    roe: Color(0xFFEB6A2F),
    roeText: Color(0xFFA83E0C),
    desk: Color(0xFFDFE6E6),
    raised: Color(0xFFFFFFFF),
    hairline: Color(0xFFD3DCDC),
    quiet: Color(0xFF52646A),
    good: Color(0xFF1F7A4D),
  );
  static const dark = Palette(
    river: Color(0xFF7CCBD4),
    roe: Color(0xFFFF9361),
    roeText: Color(0xFFFFA67D),
    desk: Color(0xFF0A1012),
    raised: Color(0xFF1B262A),
    hairline: Color(0xFF2C3A3F),
    quiet: Color(0xFFA3B4B8),
    good: Color(0xFF7ED3A4),
  );

  final Color river, roe, roeText, desk, raised, hairline, quiet, good;

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      river: mix(river, other.river),
      roe: mix(roe, other.roe),
      roeText: mix(roeText, other.roeText),
      desk: mix(desk, other.desk),
      raised: mix(raised, other.raised),
      hairline: mix(hairline, other.hairline),
      quiet: mix(quiet, other.quiet),
      good: mix(good, other.good),
    );
  }
}

final ThemeData lightTheme = _build(Brightness.light), darkTheme = _build(Brightness.dark);

ThemeData _build(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final p = dark ? Palette.dark : Palette.light;
  final surface = dark ? const Color(0xFF111A1D) : const Color(0xFFF2F6F6);
  final ink = dark ? const Color(0xFFE9F0F0) : const Color(0xFF10211F);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.river,
    onPrimary: dark ? const Color(0xFF00252B) : Colors.white,
    primaryContainer: dark ? const Color(0xFF17434B) : const Color(0xFFCFE6E8),
    onPrimaryContainer: dark ? const Color(0xFFCDEFF3) : const Color(0xFF06343B),
    secondary: p.roe,
    onSecondary: dark ? const Color(0xFF3B1300) : const Color(0xFF2B0E00),
    secondaryContainer: dark ? const Color(0xFF5A2A12) : const Color(0xFFFFE0D1),
    onSecondaryContainer: dark ? const Color(0xFFFFDCCB) : const Color(0xFF5B2108),
    error: dark ? const Color(0xFFFFB4A9) : const Color(0xFFB3261E),
    onError: dark ? const Color(0xFF5F120B) : Colors.white,
    errorContainer: dark ? const Color(0xFF7A231A) : const Color(0xFFFBDDD9),
    onErrorContainer: dark ? const Color(0xFFFFDAD4) : const Color(0xFF5C120C),
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: p.quiet,
    surfaceContainerLowest: dark ? const Color(0xFF0C1315) : Colors.white,
    surfaceContainerLow: dark ? const Color(0xFF162023) : const Color(0xFFF7FAFA),
    surfaceContainer: p.raised,
    surfaceContainerHigh: dark ? const Color(0xFF223035) : const Color(0xFFE9EFEF),
    surfaceContainerHighest: dark ? const Color(0xFF2A3A40) : const Color(0xFFE0E8E8),
    outline: dark ? const Color(0xFF7C8F94) : const Color(0xFF6C7F84),
    outlineVariant: p.hairline,
    inverseSurface: dark ? const Color(0xFFE9F0F0) : const Color(0xFF1C2B2E),
    onInverseSurface: dark ? const Color(0xFF10211F) : const Color(0xFFF2F6F6),
    inversePrimary: dark ? const Color(0xFF0B5561) : const Color(0xFF7CCBD4),
  );

  const heading = 'Bricolage Grotesque', body = 'Instrument Sans';
  TextStyle h(double size, {double height = 1.15, double spacing = -0.4}) => TextStyle(
    fontFamily: heading,
    fontWeight: FontWeight.w600,
    fontSize: size,
    height: height,
    letterSpacing: spacing,
    color: ink,
  );
  TextStyle b(double size, FontWeight weight, {double height = 1.4, Color? color}) => TextStyle(
    fontFamily: body,
    fontWeight: weight,
    fontSize: size,
    height: height,
    letterSpacing: 0,
    color: color ?? ink,
  );
  final text = TextTheme(
    displaySmall: h(36),
    headlineMedium: h(30),
    headlineSmall: h(24),
    titleLarge: h(20, spacing: -0.2),
    titleMedium: b(16, FontWeight.w600, height: 1.3),
    titleSmall: b(14, FontWeight.w600, height: 1.3),
    bodyLarge: b(16, FontWeight.w400),
    bodyMedium: b(15, FontWeight.w400),
    bodySmall: b(13, FontWeight.w400, color: p.quiet),
    labelLarge: b(15, FontWeight.w600, height: 1.2),
    labelMedium: b(13, FontWeight.w600, height: 1.2),
    labelSmall: b(12, FontWeight.w500, height: 1.2),
  );

  final round = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corner.m));
  const tall = Size(64, 48);
  // Shows which button has the keys. After a tap there is nothing to show.
  BorderSide? ring(Set<WidgetState> states) =>
      states.contains(WidgetState.focused) && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
      ? BorderSide(color: p.roe, width: 2.5, strokeAlign: BorderSide.strokeAlignOutside)
      : null;
  return ThemeData(
    useMaterial3: true,
    // The same touch-friendly sizes everywhere. Desktops would get smaller ones.
    visualDensity: VisualDensity.standard,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: surface,
    textTheme: text,
    fontFamily: body,
    extensions: [p],
    splashFactory: InkSparkle.splashFactory,
    focusColor: scheme.primary.withValues(alpha: 0.22),
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge,
      centerTitle: false,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: tall,
        shape: round,
        textStyle: text.labelLarge,
      ).copyWith(side: WidgetStateProperty.resolveWith(ring)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: tall,
        shape: round,
        textStyle: text.labelLarge,
      ).copyWith(side: WidgetStateProperty.resolveWith((s) => ring(s) ?? BorderSide(color: scheme.outline))),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: tall,
        shape: round,
        textStyle: text.labelLarge,
      ).copyWith(side: WidgetStateProperty.resolveWith(ring)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48))
          .copyWith(side: WidgetStateProperty.resolveWith(ring)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      focusColor: scheme.onPrimary.withValues(alpha: 0.3),
      elevation: 3,
      highlightElevation: 3,
      extendedTextStyle: text.labelLarge,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corner.l)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      hintStyle: text.bodyLarge!.copyWith(color: p.quiet),
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Corner.m), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Corner.m),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Corner.m),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Corner.m),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: p.hairline,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Corner.l))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corner.l)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.raised,
      surfaceTintColor: Colors.transparent,
      textStyle: text.bodyMedium,
      elevation: 6,
      shape: round,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: text.bodyMedium!.copyWith(color: scheme.onInverseSurface),
      actionTextColor: dark ? Palette.light.roeText : Palette.dark.roeText,
      shape: round,
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.titleMedium,
      subtitleTextStyle: text.bodySmall,
      iconColor: p.quiet,
      minVerticalPadding: Gap.m,
    ),
    dividerTheme: DividerThemeData(color: p.hairline, space: 1, thickness: 1),
    sliderTheme: SliderThemeData(activeTrackColor: scheme.primary, inactiveTrackColor: p.hairline, trackHeight: 4),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      textStyle: text.labelSmall!.copyWith(color: scheme.onInverseSurface),
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(Corner.s)),
    ),
  );
}
