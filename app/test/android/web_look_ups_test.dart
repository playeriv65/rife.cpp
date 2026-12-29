import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/android/web_look_ups.dart';

void main() {
  test('the signs that a page names, the largest first, then the usual places', () {
    List<String> of(String page, [String site = 'https://a.org/b']) => [
      for (final one in iconsOf(Uri.parse(site), page)) '$one',
    ];
    expect(
      of('''
<link rel="shortcut icon" href="/favicon.ico"><LINK rel='icon' href='/a_32.png' sizes='32x32'>
<link rel="icon" sizes="144x144" href="https://a.com/144.png?x=1&amp;y=2"><link rel="icon" href="/any.svg" sizes="any">
<link rel="mask-icon" sizes="512x512" href="/mask.png"><link rel="stylesheet" href="/a.css">'''),
      ['https://a.com/144.png?x=1&y=2', 'https://a.org/a_32.png', 'https://a.org/favicon.ico'],
    );
    expect(of('<link rel="icon" href="a.png"><link rel="apple-touch-icon" href="//b.org/b.png">'), [
      'https://b.org/b.png',
      'https://a.org/a.png',
      'https://a.org/favicon.ico',
    ]);
    expect(of('<link rel="icon" href="http://a.org/a.png">'), ['https://a.org/favicon.ico']);
    expect(of('<p>no head', 'https://m.a.org/'), ['https://m.a.org/favicon.ico', 'https://www.a.org/favicon.ico']);
  });

  test('a page that says "not found" is no sign', () {
    Uint8List bytes(List<int> first) => Uint8List.fromList([...first, ...List.filled(20, 0)]);
    expect(isPicture(bytes('<!DOCTYPE html>'.codeUnits)), isFalse);
    expect(isPicture(Uint8List(0)), isFalse);
    expect(isPicture(bytes([0, 0, 1, 0])), isTrue);
    expect(isPicture(bytes([0x89, 0x50, 0x4E, 0x47])), isTrue);
    expect(isPicture(bytes([0xFF, 0xD8, 0xFF])), isTrue);
    expect(isPicture(bytes('GIF89a'.codeUnits)), isTrue);
    expect(isPicture(bytes('RIFF....WEBP'.codeUnits)), isTrue);
  });

  test('what the search engine suggests', () {
    expect(
      suggestionsIn('{"AS":{"Results":[{"Type":"AS","Suggests":[{"Txt":"film"},{"Txt":"film noir"},{"No":1}]},{}]}}'),
      ['film', 'film noir'],
    );
    expect(suggestionsIn('<html>'), isEmpty);
    expect(suggestionsIn('{"AS":{"Query":"x","FullResults":0}}'), isEmpty);
  });
}
