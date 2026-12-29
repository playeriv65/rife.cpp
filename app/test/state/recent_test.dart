import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/state/recent.dart';

import '../support/memory_player.dart';

void main() {
  test('a film of another app that may not be read any more leaves the list', () async {
    final recent = Recent(await Preferences.load(MemoryStore()));
    for (final address in ['content://chat/1', '/v/a.mkv', 'content://picker/2', 'https://a.b/c']) {
      recent.add(address, title: address, position: Duration.zero, duration: const Duration(minutes: 1));
    }
    final asked = <String>[];
    await recent.check((addresses) async {
      asked.addAll(addresses);
      return ['content://picker/2'];
    });
    expect(asked, ['content://picker/2', 'content://chat/1']);
    expect(recent.all.map((seen) => seen.address), ['https://a.b/c', 'content://picker/2', '/v/a.mkv']);
  });
}
