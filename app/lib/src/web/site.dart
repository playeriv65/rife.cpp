import 'package:web/web.dart';

/// The site that this page belongs to (index.html).
final _home = Uri.parse((document.querySelector('link[rel="home"]')! as HTMLLinkElement).href);

/// Whether the page lies in the package of the browser extension (web/extension/build.mjs), which has its model in `files` beside it.
final packed = window.location.protocol == 'chrome-extension:';
final _files = packed ? Uri.parse(document.baseURI) : _home;

/// Where the packages are.
String downloads(String language) => '${_home.resolve(language == 'zh' ? '#download' : 'en/#download')}';

/// The address of a file of a release, given by its address on GitHub or by tag and name: the site has all of them once, in folders named like the tags.
String siteFile(String file) => '${_files.resolve('files/${file.split('/releases/download/').last}')}';
