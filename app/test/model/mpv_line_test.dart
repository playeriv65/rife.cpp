import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/mpv_line.dart';

void main() {
  test('drivers and filters are heard, whoever names the film is not', () {
    const printed = '''
[file] Cannot open file 'Rome': No such file
[ytdl_hook] ERROR: [youtube] dQw4: Our holiday is private
[cplayer]  (+) Video --vid=1 'Our holiday' (hevc)
[lavf] Our holiday has no index
[ffmpeg/demuxer] mov: Our holiday
[ffmpeg/video] hevc: Could not find ref with POC 12
[vo/gpu-next/vulkan] Device lost!
[rife] the driver stopped
terminate called after throwing an instance''';
    final clean = mpvOutput(printed);
    expect(mpvLine('cplayer', 'info', 'Our holiday'), isNull);
    for (final name in ['Rome', 'dQw4', 'holiday']) {
      expect(clean, isNot(contains(name)));
    }
    expect(clean, contains('[file] (about the film, left out)'));
    expect(clean, contains('POC 12'));
    expect(clean, contains('[vo/gpu-next/vulkan] Device lost!'));
    expect(clean, contains('[rife] the driver stopped'));
    expect(clean, endsWith('terminate called after throwing an instance'));
  });
}
