#ifndef RUNNER_VIDEO_AREA_H_
#define RUNNER_VIDEO_AREA_H_

#include <flutter_linux/flutter_linux.h>

// A native window over a part of `view`, in which another program shows a
// video. Mouse and keyboard go through it to Flutter. The channel "video_area"
// controls it: lib/src/desktop/window_video_area.dart.
void video_area_register(FlView* view);

#endif  // RUNNER_VIDEO_AREA_H_
