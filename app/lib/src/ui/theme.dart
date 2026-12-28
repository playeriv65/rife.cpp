import 'package:flutter/material.dart';

/// The blue of the new frame in the icon
const _seed = Color(0xFF2B74F0);

/// Greys without a tint, blue only for what is chosen or can be pressed: the colours of the site (site/src/style.css) and of the extension's popup
ColorScheme _scheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
  Color grey(int light, int dark) {
    final level = brightness == Brightness.dark ? dark : light;
    return Color.fromARGB(255, level, level, level);
  }

  Color blue(int light, int dark) => Color(brightness == Brightness.dark ? dark : light);
  return scheme.copyWith(
    primary: blue(0xFF1D62DC, 0xFF7DABFF),
    onPrimary: blue(0xFFFFFFFF, 0xFF05204F),
    primaryContainer: blue(0xFFDCE8FC, 0xFF1C2F52),
    onPrimaryContainer: blue(0xFF0B2F73, 0xFFD6E4FF),
    secondary: grey(0x5C, 0xC4),
    onSecondary: grey(0xFF, 0x1A),
    secondaryContainer: blue(0xFFDCE8FC, 0xFF1C2F52),
    onSecondaryContainer: blue(0xFF0B2F73, 0xFFD6E4FF),
    surface: grey(0xFF, 0x0E),
    onSurface: grey(0x1A, 0xF0),
    onSurfaceVariant: grey(0x5C, 0xAB),
    surfaceDim: grey(0xE4, 0x0E),
    surfaceBright: grey(0xFF, 0x36),
    surfaceContainerLowest: grey(0xFF, 0x08),
    surfaceContainerLow: grey(0xF7, 0x16),
    surfaceContainer: grey(0xF3, 0x1A),
    surfaceContainerHigh: grey(0xEE, 0x22),
    surfaceContainerHighest: grey(0xE8, 0x2A),
    outline: grey(0x8A, 0x80),
    outlineVariant: grey(0xD6, 0x36),
    inverseSurface: grey(0x2C, 0xE6),
    onInverseSurface: grey(0xF4, 0x20),
    surfaceTint: Colors.transparent,
  );
}

/// Light or dark as the system is. Chinese text uses each system's own font, in its simplified forms.
ThemeData panelTheme(Brightness brightness) {
  return ThemeData(
    colorScheme: _scheme(brightness),
    fontFamilyFallback: const ['Microsoft YaHei UI', 'PingFang SC', 'Noto Sans CJK SC'],
    chipTheme: const ChipThemeData(showCheckmark: false),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    // Close together for a mouse, large enough for a finger
    visualDensity: VisualDensity.adaptivePlatformDensity,
  );
}
