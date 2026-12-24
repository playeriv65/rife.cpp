import 'package:web/web.dart';

/// The site that this page belongs to (index.html).
final _home = Uri.parse((document.querySelector('link[rel="home"]')! as HTMLLinkElement).href);

/// Where the packages are.
String downloads(String language) => '${_home.resolve(language == 'zh' ? '#download' : 'en/#download')}';

/// The address of a file of a release, given by its address on GitHub or by tag and name: the site has all of them once, in folders named like the tags.
String siteFile(String file) => '${_home.resolve('files/${file.split('/releases/download/').last}')}';
