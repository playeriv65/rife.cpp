import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/web_site.dart';

void main() {
  test('what is typed is an address or a search', () {
    for (final (typed, wanted) in [
      ('example.com', 'https://example.com'),
      (' http://example.com/a?b=c ', 'https://example.com/a?b=c'),
      ('https://example.com:8443/', 'https://example.com:8443/'),
      ('new frames', 'https://www.bing.com/search?q=new+frames'),
      ('补帧', 'https://www.bing.com/search?q=%E8%A1%A5%E5%B8%A7'),
      ('what is example.com', 'https://www.bing.com/search?q=what+is+example.com'),
      ('javascript:alert(1)', 'https://www.bing.com/search?q=javascript%3Aalert%281%29'),
      ('file:///etc/passwd', 'https://www.bing.com/search?q=file%3A%2F%2F%2Fetc%2Fpasswd'),
      ('  ', null),
    ]) {
      expect(addressFor(typed), wanted, reason: typed);
    }
  });

  test('the list of the package', () {
    final sites = WebSite.listFrom(File('../web/webview/sites/sites.json').readAsStringSync());
    expect(sites.every((site) => site.address.startsWith('https://') && site.host.contains('.')), isTrue);
    expect(sites.map((site) => site.host).toSet(), hasLength(sites.length));
    final douyu = sites.singleWhere((site) => site.host == 'douyu.com');
    expect((douyu.nameIn('zh'), douyu.nameIn('en')), ('斗鱼', 'Douyu'));
    // Douyin's page for phones stays empty
    expect(sites.singleWhere((site) => site.host == 'douyin.com').desktop, isTrue);
  });
}
