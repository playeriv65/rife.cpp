import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/act.dart';
import '../state/playback.dart';
import 'home_page.dart';

/// The menus at the top of a Mac's screen. What a film can do is in its window; here is what every program there has.
class AppMenuBar extends StatelessWidget {
  final List<Section> sections;
  final ValueChanged<Section> onSection;
  final VoidCallback onOpen;
  final Playback playback;
  final Widget child;
  const AppMenuBar({
    super.key,
    required this.sections,
    required this.onSection,
    required this.onOpen,
    required this.playback,
    required this.child,
  });

  /// Closes the film, or without one the window and with it the program.
  void _close() => playback.alone
      ? playback.controls.act(Act.close)
      : ServicesBinding.instance.exitApplication(AppExitType.cancelable);

  static SingleActivator _command(LogicalKeyboardKey key) => SingleActivator(key, meta: true);

  static PlatformMenuItem _ofSystem(PlatformProvidedMenuItemType type) => PlatformProvidedMenuItem(type: type);

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    const digits = [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3];
    final pages = [...sections.where((section) => section != Section.settings)];
    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: 'RIFE Kit',
          menus: [
            PlatformMenuItemGroup(members: [_ofSystem(PlatformProvidedMenuItemType.about)]),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l10n.settingsMenu,
                  shortcut: _command(LogicalKeyboardKey.comma),
                  onSelected: () => onSection(Section.settings),
                ),
              ],
            ),
            PlatformMenuItemGroup(members: [_ofSystem(PlatformProvidedMenuItemType.servicesSubmenu)]),
            PlatformMenuItemGroup(
              members: [
                _ofSystem(PlatformProvidedMenuItemType.hide),
                _ofSystem(PlatformProvidedMenuItemType.hideOtherApplications),
                _ofSystem(PlatformProvidedMenuItemType.showAllApplications),
              ],
            ),
            PlatformMenuItemGroup(members: [_ofSystem(PlatformProvidedMenuItemType.quit)]),
          ],
        ),
        PlatformMenu(
          label: l10n.fileMenu,
          menus: [
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(label: l10n.openMenu, shortcut: _command(LogicalKeyboardKey.keyO), onSelected: onOpen),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(label: l10n.close, shortcut: _command(LogicalKeyboardKey.keyW), onSelected: _close),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l10n.viewMenu,
          menus: [
            PlatformMenuItemGroup(
              members: [
                for (final (i, section) in pages.indexed)
                  PlatformMenuItem(
                    label: section.label(l10n, extension: false),
                    shortcut: _command(digits[i]),
                    onSelected: () => onSection(section),
                  ),
              ],
            ),
            PlatformMenuItemGroup(members: [_ofSystem(PlatformProvidedMenuItemType.toggleFullScreen)]),
          ],
        ),
        PlatformMenu(
          label: l10n.windowMenu,
          menus: [
            PlatformMenuItemGroup(
              members: [
                _ofSystem(PlatformProvidedMenuItemType.minimizeWindow),
                _ofSystem(PlatformProvidedMenuItemType.zoomWindow),
              ],
            ),
            PlatformMenuItemGroup(members: [_ofSystem(PlatformProvidedMenuItemType.arrangeWindowsInFront)]),
          ],
        ),
      ],
      child: child,
    );
  }
}
