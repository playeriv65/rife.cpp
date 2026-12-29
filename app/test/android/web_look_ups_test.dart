import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/android/web_look_ups.dart';

void main() {
  test('the largest sign that a page names', () {
    expect(
      iconIn('''
<link rel="shortcut icon" href="/favicon.ico"><LINK rel='icon' href='/a_32.png' sizes='32x32'>
<link rel="icon" sizes="144x144" href="https://a.com/144.png?x=1&amp;y=2"><link rel="icon" href="/any.svg" sizes="any">
<link rel="mask-icon" sizes="512x512" href="/mask.png"><link rel="stylesheet" href="/a.css">'''),
      'https://a.com/144.png?x=1&y=2',
    );
    expect(iconIn('<link rel="icon" href="a.png"><link rel="apple-touch-icon" href="b.png">'), 'b.png');
    expect(iconIn('<p>no head'), isNull);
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
