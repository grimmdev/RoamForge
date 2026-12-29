import 'package:material_ui/material_ui.dart';

/// Metrolist-inspired Material 3 Expressive theme builder.
/// Supports dynamic colors (Android Material You), custom seed accents,
/// dark-first tonal surfaces, and optional pure black (AMOLED) mode.
class RoamForgeTheme {
  static const Color defaultSeed = Color(0xFFFF6D3F); // FlashForge ember orange

  static const List<Color> seedPresets = [
    Color(0xFFFF6D3F), // Ember Orange
    Color(0xFF4F8CFF), // Electric Blue
    Color(0xFF00BFA5), // Teal Mint
    Color(0xFF9C7CFF), // Iris Violet
    Color(0xFFFF5C8A), // Rose Coral
    Color(0xFFF5B700), // Amber Gold
  ];

  static ThemeData build({
    required ColorScheme scheme,
    required bool isDark,
    bool pureBlack = false,
  }) {
    final effectiveScheme = (isDark && pureBlack)
        ? scheme.copyWith(
            surface: Colors.black,
            surfaceContainerLowest: Colors.black,
            surfaceContainerLow: const Color(0xFF0A0A0C),
            surfaceContainer: const Color(0xFF121216),
            surfaceContainerHigh: const Color(0xFF1A1A20),
            surfaceContainerHighest: const Color(0xFF23232B),
          )
        : scheme;

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: effectiveScheme,
      brightness: isDark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: effectiveScheme.surface,
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: effectiveScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          color: effectiveScheme.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        color: effectiveScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        side: BorderSide.none,
        backgroundColor: effectiveScheme.surfaceContainerHigh,
        selectedColor: effectiveScheme.secondaryContainer,
        labelStyle: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: effectiveScheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: effectiveScheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: effectiveScheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: effectiveScheme.surfaceContainerLow,
        indicatorColor: effectiveScheme.secondaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        height: 74,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: effectiveScheme.surfaceContainerLow,
        indicatorColor: effectiveScheme.secondaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        selectedIconTheme: IconThemeData(color: effectiveScheme.onSecondaryContainer),
        unselectedIconTheme: IconThemeData(color: effectiveScheme.onSurfaceVariant),
        labelType: NavigationRailLabelType.all,
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 8,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        activeTrackColor: effectiveScheme.primary,
        inactiveTrackColor: effectiveScheme.surfaceContainerHighest,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: effectiveScheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    );
  }
}
