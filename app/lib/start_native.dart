import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'src/android/phone.dart';
import 'src/android/phone_files.dart';
import 'src/android/phone_mpv.dart';
import 'src/android/phone_rife.dart';
import 'src/android/phone_web_pages.dart';
import 'src/android/web_look_ups.dart';
import 'src/desktop/comparison_folder.dart';
import 'src/desktop/desktop_browsers.dart';
import 'src/desktop/desktop_files.dart';
import 'src/desktop/file_log.dart';
import 'src/desktop/file_store.dart';
import 'src/desktop/folders.dart';
import 'src/desktop/http_reports.dart';
import 'src/desktop/licenses.dart';
import 'src/desktop/mpv_host.dart';
import 'src/desktop/mpv_library.dart';
import 'src/desktop/mpv_player.dart';
import 'src/desktop/native_window.dart';
import 'src/desktop/process_rife.dart';
import 'src/model/comparison.dart';
import 'src/model/found_browser.dart';
import 'src/state/log.dart';
import 'src/state/logged_rife.dart';
import 'src/state/preferences.dart';
import 'src/state/recent.dart';
import 'src/state/site_icons.dart';
import 'src/state/web_library.dart';
import 'src/ui/about.dart';
import 'src/ui/app.dart';

/// [arguments]: a video to play.
Future<Widget> start(List<String> arguments) =>
    Platform.isAndroid ? _onPhone() : _onDesktop(arguments.where((a) => !a.startsWith('-')).firstOrNull);

/// The pages of the browser extension in the stores, given when the program is built; empty until it is there. Without one the page of the tools shows how to load it from a folder.
const _stores = {
  BrowserKind.chrome: String.fromEnvironment('CHROME_STORE'),
  BrowserKind.edge: String.fromEnvironment('EDGE_STORE'),
};

/// The address for reports is given when the program is built (docs/release.md, "Reports"). Without one there are none.
const _address = String.fromEnvironment('REPORTS');
final _reports = _address.isEmpty ? null : HttpReports(Uri.parse(_address));

String _system([String? model]) => [?model, Platform.operatingSystemVersion].join(', ').replaceAll('"', '');

Log _log(Folders folders, String system, {bool endsHidden = false}) {
  final log = Log(FileLog.of(folders), endsHidden: endsHidden);
  final names = Platform.environment;
  [names['USERNAME'], names['USER'], names['COMPUTERNAME'], Platform.localHostname].nonNulls.forEach(log.cleaner.hide);
  return log
    ..start('RIFE Kit $version, $system')
    ..catchErrors();
}

Demo? _demo(Folders folders) {
  final film = File(folders.demo);
  return film.existsSync() ? (address: film.path, version: '${film.lengthSync()}') : null;
}

Future<Widget> _onDesktop(String? video) async {
  final folders = Folders.find(), system = _system();
  final log = _log(folders, system);
  if (Platform.isMacOS) LicenseRegistry.addLicense(() => licensesOf(folders));
  final window = NativeWindow(onEnding: log.end, pictureBelow: Platform.isMacOS);
  return PanelApp(
    log: log,
    reports: _reports,
    platform: Platform.operatingSystem,
    system: system,
    rife: LoggedRife(ProcessRife.of(folders, said: (line) => log.add('rife', line)), log),
    files: DesktopFiles(),
    player: MpvPlayer(
      Platform.isMacOS ? _mpvOnMac(folders) : MpvProcess(folders),
      folders,
      said: (line) => log.add('mpv', line),
    ),
    window: window,
    preferences: await Preferences.load(FileStore.of(folders)),
    video: video ?? (Platform.isMacOS ? await window.firstHanded() : null),
    handed: window.handed,
    menuBar: Platform.isMacOS,
    demo: _demo(folders),
    // The other methods have no engine for Metal
    comparisons: Platform.isMacOS ? null : ComparisonFolder(folders.comparisons),
    setsUpPlayers: Platform.isWindows,
    browsers: Platform.isWindows ? DesktopBrowsers(folders) : null,
    stores: {
      for (final MapEntry(:key, :value) in _stores.entries)
        if (value.isNotEmpty) key: value,
    },
  );
}

/// Below what Flutter draws, in a view of the window (macos/Runner/AppWindow.swift). The libraries are in the bundle's folder `Frameworks`.
MpvLibrary _mpvOnMac(Folders folders) => MpvLibrary(
  folders,
  library: '@rpath/libmpv_host.dylib',
  engine: '@rpath/librife.dylib',
  settings: const {
    'vo': 'gpu-next',
    'gpu-api': 'vulkan',
    'gpu-context': 'macembed',
    'force-window': 'yes',
    'ao': 'coreaudio',
  },
  drawsInPicture: true,
  secondProgram: folders.tool('glance', 'player'),
);

Future<Widget> _onPhone() async {
  final phone = await Phone.find();
  final folders = phone.folders, system = _system(phone.model);
  final log = _log(folders, system, endsHidden: true);
  LicenseRegistry.addLicense(() => licensesOf(folders));
  final mpv = MpvLibrary(
    folders,
    library: 'libmpv_host.so',
    engine: 'librife.so',
    settings: PhoneMpv.settingsFor(folders),
    megahertz: PhoneMpv.megahertz,
    certificates: phone.certificates,
    nameOf: phone.nameOf,
    screen: phone.screen,
  );
  final rife = ProcessRife(
    '${phone.libraries}/librife_program.so',
    environment: folders.environment,
    said: (line) => log.add('rife', line),
  );
  final preferences = await Preferences.load(FileStore.of(folders));
  await Recent(preferences).check(phone.readable);
  return PanelApp(
    log: log,
    reports: _reports,
    platform: Platform.operatingSystem,
    system: system,
    rife: LoggedRife(PhoneRife(rife, phone), log),
    files: PhoneFiles(phone),
    player: MpvPlayer(mpv, folders, said: (line) => log.add('mpv', line)),
    window: NativeWindow(pictureBelow: true),
    preferences: preferences,
    handheld: phone,
    browserParts: (
      pages: PhoneWebPages(kernels: folders.kernels, certificates: phone.certificates, megahertz: PhoneMpv.megahertz),
      library: await WebLibrary.load(FileStore(File(p.join(folders.settings, 'browser.json')))),
      icons: SiteIcons(IconFiles(folders)),
      suggestions: BingSuggestions(),
    ),
    video: await phone.opened,
    demo: _demo(folders),
    comparisons: ComparisonFolder(folders.comparisons),
  );
}
