import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:chinese_font_library/chinese_font_library.dart';
import 'package:dynamic_color/dynamic_color.dart';

import 'package:fladder/theme/fonts.dart';
import 'package:fladder/theme/rounded_predictive_back.dart';

ColorScheme? generateDynamicColourSchemes(ColorScheme? theme, DynamicSchemeVariant dynamicSchemeVariant) {
  if (theme == null) return null;
  // The neon scheme is hand-picked for contrast; re-seeding would wash out both colours.
  if (theme.primary == FladderTheme.neonScheme(theme.brightness).primary) return theme;
  var base = ColorScheme.fromSeed(
    seedColor: theme.primary,
    dynamicSchemeVariant: dynamicSchemeVariant,
    brightness: theme.brightness,
  );

  var newScheme = _insertAdditionalColours(base);

  return newScheme.harmonized();
}

ColorScheme _insertAdditionalColours(ColorScheme scheme) => scheme.copyWith(
      surface: scheme.surface,
      surfaceDim: scheme.surfaceDim,
      surfaceBright: scheme.surfaceBright,
      surfaceContainerLowest: scheme.surfaceContainerLowest,
      surfaceContainerLow: scheme.surfaceContainerLow,
      surfaceContainer: scheme.surfaceContainer,
      surfaceContainerHigh: scheme.surfaceContainerHigh,
      surfaceContainerHighest: scheme.surfaceContainerHighest,
    );

class FladderTheme {
  /// Labelled buttons, chips and toggles: square with slightly softened corners, never pills.
  static const buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(6)));
  static RoundedRectangleBorder get smallShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  static RoundedRectangleBorder get defaultShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  static RoundedRectangleBorder get largeShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));

  /// Panels that lie over a page (sheets): see-through, denser where the text starts.
  static BoxDecoration panel(ColorScheme scheme, {AlignmentGeometry from = Alignment.topCenter}) => BoxDecoration(
        borderRadius: FladderTheme.defaultShape.borderRadius,
        gradient: LinearGradient(
          begin: from,
          end: from == Alignment.topCenter ? Alignment.bottomCenter : AlignmentDirectional.centerEnd,
          colors: [scheme.surfaceContainer.withValues(alpha: 0.75), scheme.surfaceContainer.withValues(alpha: 0.95)],
        ),
      );

  static BoxDecoration get defaultPosterDecoration => BoxDecoration(
        borderRadius: FladderTheme.smallShape.borderRadius,
        border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
      );

  static ThemeData theme(ColorScheme? colorScheme, DynamicSchemeVariant dynamicSchemeVariant) {
    final ColorScheme? scheme = generateDynamicColourSchemes(colorScheme, dynamicSchemeVariant);

    final buttonSides = WidgetStateProperty.resolveWith(
      (states) {
        return BorderSide(
          width: 3,
          color: scheme?.onPrimaryContainer.withValues(alpha: states.contains(WidgetState.focused) ? 1.0 : 0.0) ??
              Colors.transparent,
        );
      },
    );

    final textTheme = FladderFonts.rubikTextTheme(
      const TextTheme(),
    );
    return ThemeData(
      useMaterial3: true,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: RoundedPredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),
      colorScheme: scheme,
      sliderTheme: SliderThemeData(
        trackHeight: 8,
        inactiveTrackColor: scheme?.outline.withValues(alpha: 0.5),
        thumbColor: colorScheme?.onSurface,
        valueIndicatorColor: colorScheme?.primaryContainer,
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme?.onPrimaryContainer,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 3,
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: smallShape,
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: FladderTheme.defaultShape.borderRadius),
        collapsedShape: RoundedRectangleBorder(borderRadius: FladderTheme.defaultShape.borderRadius),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: const CircleBorder(),
        backgroundColor: scheme?.primary,
        foregroundColor: scheme?.onPrimary,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme?.secondary,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme?.onSecondary),
        actionTextColor: scheme?.onSecondary,
        closeIconColor: scheme?.onSecondary,
        behavior: SnackBarBehavior.fixed,
        shape: RoundedRectangleBorder(borderRadius: FladderTheme.defaultShape.borderRadius),
        elevation: 5,
        dismissDirection: DismissDirection.horizontal,
      ),
      tooltipTheme: TooltipThemeData(
        textAlign: TextAlign.center,
        waitDuration: const Duration(milliseconds: 500),
        textStyle: TextStyle(
          color: scheme?.onSurface,
        ),
        decoration: BoxDecoration(
          borderRadius: defaultShape.borderRadius,
          color: scheme?.surface,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const Icon(Icons.check_rounded);
          }
          return null;
        }),
        trackOutlineWidth: const WidgetStatePropertyAll(1),
      ),
      navigationBarTheme: const NavigationBarThemeData(),
      dialogTheme: DialogThemeData(
        shape: defaultShape,
        backgroundColor: scheme?.surfaceContainerHigh.withValues(alpha: 0.85),
      ),
      scrollbarTheme: ScrollbarThemeData(
          radius: const Radius.circular(16),
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered)) {
              return colorScheme?.primary;
            }
            return null;
          })),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme?.surface.withValues(alpha: 0.85),
      ),
      buttonTheme: const ButtonThemeData(shape: buttonShape),
      chipTheme: ChipThemeData(
        side: BorderSide(width: 1, color: scheme?.onSurface.withValues(alpha: 0.05) ?? Colors.white),
        shape: buttonShape,
        // Selected is pink everywhere; green stays for things you press.
        selectedColor: scheme?.primaryContainer,
        checkmarkColor: scheme?.onPrimaryContainer,
      ),
      popupMenuTheme: PopupMenuThemeData(
        shape: defaultShape,
        color: scheme?.surfaceContainerHigh.withValues(alpha: 0.85),
        iconColor: scheme?.onSurface,
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused)
            ? BorderSide(width: 2, color: scheme?.onSurface ?? Colors.white)
            : BorderSide(color: (scheme?.onSurface ?? Colors.white).withValues(alpha: 0.35))),
        constraints: const BoxConstraints(minHeight: 44),
      ),
      listTileTheme: ListTileThemeData(
        shape: defaultShape,
      ),
      dividerTheme: DividerThemeData(
        indent: 6,
        endIndent: 6,
        color: scheme?.onSurface.withAlpha(30),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((state) {
            if (state.contains(WidgetState.selected)) {
              return scheme?.primaryContainer;
            }
            return scheme?.surfaceContainer;
          }),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 8, horizontal: 12)),
          elevation: const WidgetStatePropertyAll(5),
          side: const WidgetStatePropertyAll(BorderSide.none),
          shape: const WidgetStatePropertyAll(buttonShape),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(CircleBorder()),
          side: buttonSides,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          // Neutral icons/text on secondary buttons; the accent stays reserved for the main action.
          foregroundColor: scheme != null ? WidgetStatePropertyAll(scheme.onSurface) : null,
          shape: const WidgetStatePropertyAll(buttonShape),
          side: buttonSides,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(buttonShape),
          side: buttonSides,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(buttonShape),
          side: buttonSides,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(buttonShape),
          side: buttonSides,
        ),
      ),
      textTheme: textTheme.copyWith(
        titleMedium: textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  static ColorScheme defaultScheme(Brightness brightness) => neonScheme(brightness);

  /// The app icon's pink and green on near-black (or paper), everything else neutral.
  /// Errors are orange so they never read as the pink accent. Contrast is checked in test/theme_contrast_test.dart.
  static ColorScheme neonScheme(Brightness brightness) => brightness == Brightness.dark
      ? const ColorScheme(
          brightness: Brightness.dark,
          primary: Color(0xFFF53E9C),
          onPrimary: Color(0xFF1A0010),
          primaryContainer: Color(0xFF301C29),
          onPrimaryContainer: Color(0xFFFAF7F2),
          primaryFixed: Color(0xFFF53E9C),
          primaryFixedDim: Color(0xFFF53E9C),
          onPrimaryFixed: Color(0xFF1A0010),
          onPrimaryFixedVariant: Color(0xFF1A0010),
          secondary: Color(0xFF23F659),
          onSecondary: Color(0xFF00170A),
          secondaryContainer: Color(0xFF0E3319),
          onSecondaryContainer: Color(0xFFB2FFC4),
          tertiary: Color(0xFFF5E663),
          onTertiary: Color(0xFF171400),
          tertiaryContainer: Color(0xFF35310F),
          onTertiaryContainer: Color(0xFFFBF3A6),
          error: Color(0xFFFF8A4C),
          onError: Color(0xFF1C0900),
          errorContainer: Color(0xFF47200A),
          onErrorContainer: Color(0xFFFFD9C4),
          surface: Color(0xFF0F0F0F),
          surfaceDim: Color(0xFF0F0F0F),
          surfaceBright: Color(0xFF3F2937),
          surfaceContainerLowest: Color(0xFF090307),
          surfaceContainerLow: Color(0xFF170A13),
          surfaceContainer: Color(0xFF1E0F19),
          surfaceContainerHigh: Color(0xFF271521),
          surfaceContainerHighest: Color(0xFF301C29),
          onSurface: Color(0xFFFAF7F2),
          onSurfaceVariant: Color(0xFFCBB7C3),
          outline: Color(0xFF947A8A),
          outlineVariant: Color(0xFF4A3040),
          inverseSurface: Color(0xFFFAF7F2),
          onInverseSurface: Color(0xFF1E0F19),
          inversePrimary: Color(0xFFB8005F),
          surfaceTint: Colors.transparent,
          shadow: Colors.black,
          scrim: Colors.black,
        )
      : const ColorScheme(
          brightness: Brightness.light,
          primary: Color(0xFFC00B67),
          onPrimary: Color(0xFFFFFFFF),
          primaryContainer: Color(0xFFE8E0DF),
          onPrimaryContainer: Color(0xFF2B0A20),
          primaryFixed: Color(0xFFC00B67),
          primaryFixedDim: Color(0xFFC00B67),
          onPrimaryFixed: Color(0xFFFFFFFF),
          onPrimaryFixedVariant: Color(0xFFFFFFFF),
          secondary: Color(0xFF087229),
          onSecondary: Color(0xFFFFFFFF),
          secondaryContainer: Color(0xFFBFF7CD),
          onSecondaryContainer: Color(0xFF00300F),
          tertiary: Color(0xFF6B5F00),
          onTertiary: Color(0xFFFFFFFF),
          tertiaryContainer: Color(0xFFF7EC9C),
          onTertiaryContainer: Color(0xFF221E00),
          error: Color(0xFFA63A00),
          onError: Color(0xFFFFFFFF),
          errorContainer: Color(0xFFFFDBCA),
          onErrorContainer: Color(0xFF3A1300),
          surface: Color(0xFFFAF7F2),
          surfaceDim: Color(0xFFE0D9D6),
          surfaceBright: Color(0xFFFFFFFF),
          surfaceContainerLowest: Color(0xFFFFFFFF),
          surfaceContainerLow: Color(0xFFF6F1EE),
          surfaceContainer: Color(0xFFF2ECE9),
          surfaceContainerHigh: Color(0xFFEDE6E4),
          surfaceContainerHighest: Color(0xFFE8E0DF),
          onSurface: Color(0xFF2B0A20),
          onSurfaceVariant: Color(0xFF5F4656),
          outline: Color(0xFF86707D),
          outlineVariant: Color(0xFFCFC3C6),
          inverseSurface: Color(0xFF2B0A20),
          onInverseSurface: Color(0xFFFAF7F2),
          inversePrimary: Color(0xFFF53E9C),
          surfaceTint: Colors.transparent,
          shadow: Colors.black,
          scrim: Colors.black,
        );

  /// Apply Chinese system font to a light theme (for Windows, macOS, Android, iOS)
  static ThemeData applyChineseFontToTheme({
    required ThemeData lightTheme,
    required ThemeData darkTheme,
  }) {
    return lightTheme.copyWith(
      textTheme: lightTheme.textTheme.useSystemChineseFont(Brightness.light),
      primaryTextTheme: lightTheme.primaryTextTheme.useSystemChineseFont(
        Brightness.light,
      ),
    );
  }

  /// Apply Chinese system font to a dark theme (for Windows, macOS, Android, iOS)
  static ThemeData applyChineseFontToDarkTheme({required ThemeData darkTheme}) {
    return darkTheme.copyWith(
      textTheme: darkTheme.textTheme.useSystemChineseFont(Brightness.dark),
      primaryTextTheme: darkTheme.primaryTextTheme.useSystemChineseFont(
        Brightness.dark,
      ),
    );
  }
}
