#ifndef RUNNER_APP_WINDOW_H_
#define RUNNER_APP_WINDOW_H_

#include <flutter_linux/flutter_linux.h>

// Lets Flutter control the window of `view`, and leave a part of it to another
// program that shows a video there; mouse and keys go through that to Flutter.
// The channel "app_window": lib/src/desktop/native_window.dart.
void app_window_register(FlView* view);

#endif  // RUNNER_APP_WINDOW_H_
