import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';

/// The version of this program, which is that of the engine; test/version_test.dart compares them.
const version = '0.1.0';

/// What this program is made of. The names and the credit of the [demo] stay as their owners write them.
void showAbout(BuildContext context, {required bool demo, required bool browser}) {
  final l10n = L10n.of(context);
  showAboutDialog(
    context: context,
    applicationName: 'RIFE Kit',
    applicationVersion: version,
    children: [
      Text(browser ? l10n.madeWithBrowser : l10n.madeWith),
      const SelectableText('https://github.com/playeriv65/rife.cpp'),
      if (demo) ...[
        const SizedBox(height: 16),
        Text(l10n.aboutDemo),
        const SelectableText(
          '(CC) Blender Foundation | mango.blender.org\n'
          'CC BY 3.0, https://creativecommons.org/licenses/by/3.0/',
        ),
      ],
    ],
  );
}
