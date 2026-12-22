import 'package:flutter/material.dart';

const _seed = Color(0xFF2B6777);

/// Light or dark as the system is. Chinese text uses each system's own font, in its simplified forms.
ThemeData panelTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
  return ThemeData(
    colorScheme: scheme,
    fontFamilyFallback: const ['Microsoft YaHei UI', 'PingFang SC', 'Noto Sans CJK SC'],
    chipTheme: const ChipThemeData(showCheckmark: false),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    visualDensity: VisualDensity.compact,
  );
}
