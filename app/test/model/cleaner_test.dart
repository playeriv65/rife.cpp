// Names, paths, links and the user must not get into the log, however a program words its line.

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/cleaner.dart';

void main() {
  /// None of these pieces may be left, in a line of a file that nobody has named before.
  const lines = {
    r'Cannot open file C:\Users\Wang Wei\Videos\Holiday in Rome.mkv: No such file': ['Wang', 'Rome', 'Videos'],
    r"Cannot open file 'C:\\Users\\Wang Wei\\影片\\活着 1994.mkv'": ['Wang', '活着', '影片'],
    r'Failed to open D:/Filme/Größe & Glück/das.boot.1981.mp4.': ['Filme', 'Glück', 'boot'],
    r'\\nas-wang\share\family\baby.mov: access denied': ['wang', 'family', 'baby'],
    r'\\?\C:\Users\wang\a.txt': ['wang', 'a.txt'],
    '/home/wang/视频/我的 婚礼 (final).mp4: Invalid data found when processing input': ['wang', '婚礼', '视频'],
    "/home/wang/Don't Look Up.mkv: Permission denied": ['wang', 'Look', 'Don'],
    "Can't write '/media/wang/My Dad's disk/clip one'.": ['wang', 'Dad', 'disk'],
    '/run/media/wang/Backup Disk/Season 1: The Start/x: Input/output error': ['wang', 'Backup', 'Season'],
    '~/Movies/secret': ['Movies', 'secret'],
    'file:///home/wang/%E6%B4%BB%E7%9D%80.mkv not found': ['wang', '%E6'],
    'Opening https://user:pass@example.com/watch?v=dQw4w9WgXcQ&t=3 failed': ['pass', 'example', 'dQw4'],
    'https://example.com/我的 电影.mkv returned 404': ['example', '电影'],
    'smb://nas/films/one two.mkv': ['nas', 'films', 'two'],
    'content://com.android.providers.media.documents/document/video%3A1234': ['1234', 'providers'],
    'blob:https://rifecpp.example/6a7b#%E6%B4%BB.mp4': ['6a7b', '%E6'],
    'Could not resolve host: films.example.org': ['example'],
    'Failed to connect to films.example.org port 443 after 3 ms': ['example'],
    'Connection to 192.168.1.77:8096 refused': ['192'],
    'No protocol handler for 我的电影.mkv': ['电影'],
    '[mov,mp4,m4a] 婚礼.MOV has no index': ['婚礼'],
    'subtitles=Holiday.zh-CN.srt': ['Holiday'],
    'mail wang.wei@example.com': ['wang', 'example'],
    'GPU-1a2b3c4d-1111-2222-3333-444455556666': ['1a2b', '4444'],
    'uuid 1a2b3c4d111122223333444455556666': ['1a2b'],
  };
  for (final MapEntry(key: line, value: pieces) in lines.entries) {
    test('nothing is left of: $line', () {
      final clean = Cleaner()(line).toLowerCase();
      for (final piece in pieces) {
        expect(clean, isNot(contains(piece.toLowerCase())));
      }
    });
  }

  test('what a bug is found by stays', () {
    for (final line in const [
      'NVIDIA GeForce RTX 4070 Ti, driver 581.42.0.0, Vulkan 1.4.312',
      'AMD Radeon 780M Graphics, driver 32.0.21030.2001',
      'VK_ERROR_DEVICE_LOST at vkQueueSubmit2: the driver stopped, 1920x1080 23.976/24 fps, 3.2 MB/s',
      'mean 6.1 ms, P95 7.0 ms, 60 of 60 shown; kernels matrix 16x16x16',
      '#3 Playback._start (package:rife_panel/src/state/playback.dart:401:9)',
      'exit status -1073741819',
    ]) {
      expect(Cleaner()(line), line);
    }
    expect(Cleaner()(r'fault in C:\Windows\System32\DriverStore\nv 1\nvoglv64.dll'), 'fault in <path>nvoglv64.dll');
    expect(
      Cleaner()("Cannot load '/opt/x/librife-kit.so': wrong ELF class"),
      "Cannot load '<path>librife-kit.so': wrong ELF class",
    );
  });

  test('a film that was opened is hidden wherever its name turns up', () {
    final clean = Cleaner()
      ..hide(r'C:\Users\Wang Wei\影片\活着.mkv')
      ..hide('/home/li/Films/The Third Man (1949)/The Third Man.mkv')
      ..hide('/srv/It.mkv')
      ..hide('/srv/12.mkv');
    expect(clean('title 活着, chapter 1'), 'title <name>, chapter 1');
    expect(clean('playing the third man in 影片'), 'playing <name> in <name>');
    expect(clean('The Third Man (1949)'), '<name>');
    expect(clean('It failed after 12 frames'), '<name> failed after 12 frames');
    expect(clean('limit Italy'), 'limit Italy');
    expect(clean(Uri.encodeComponent('活着')), '<name>');
  });

  test('a link that was opened is hidden with its parts', () {
    final clean = Cleaner()..hide('https://films.example.org/watch/dQw4w9WgXcQ?list=PL123456');
    expect(clean('[youtube] dQw4w9WgXcQ: Video unavailable'), '[youtube] <name>: Video unavailable');
    expect(clean('films.example.org said PL123456'), '<name> said <name>');
  });

  test('the name of the user and of the computer', () {
    final clean = Cleaner()
      ..hide('wei')
      ..hide('WEI-LAPTOP');
    expect(clean('Wei on wei-laptop weighs'), '<name> on <name> weighs');
  });

  test('values of any shape', () {
    expect(
      Cleaner().all({
        'a': ['/home/wang/x', 3, null, true],
        '/home/wang/y.mkv': {'b': 'fine'},
      }),
      {
        'a': ['<path>', 3, null, true],
        '<path>': {'b': 'fine'},
      },
    );
  });

  test('a very long line does not take long', () {
    final watch = Stopwatch()..start();
    for (final text in ['/' * 100000, 'a.' * 50000, "'" * 100000, '/a ' * 30000, ': ' * 50000, '\\' * 100000]) {
      expect(Cleaner()(text).length, lessThanOrEqualTo(Cleaner.longest));
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
