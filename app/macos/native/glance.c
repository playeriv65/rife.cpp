// The second mpv, for the pictures at the seek bar (lib/src/desktop/mpv_glance.dart): takes options as mpv does, and one file. It ends when nobody has asked for a
// picture for half a minute, or when it is told to. Other systems have the program mpv for this, with the script player/glance.lua.
#include <mpv/client.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

int main(int count, char **given) {
  mpv_handle *mpv = mpv_create();
  if (!mpv) return 1;
  bool options = true;
  const char *file = NULL;
  for (int i = 1; i < count; i++) {
    char *text = given[i], *value;
    if (options && !strcmp(text, "--")) {
      options = false;
    } else if (options && !strncmp(text, "--", 2)) {
      if ((value = strchr(text, '='))) *value++ = 0;
      // Some are of the scripts, which this mpv does not have
      mpv_set_option_string(mpv, text + 2, value ? value : "yes");
    } else {
      file = text;
    }
  }
  const int wrong = mpv_initialize(mpv);
  if (wrong < 0 || !file) {
    fprintf(stderr, "%s\n", mpv_error_string(wrong));
    return 1;
  }
  const char *open[] = {"loadfile", file, NULL};
  mpv_command_async(mpv, 0, open);
  mpv_observe_property(mpv, 0, "time-pos", MPV_FORMAT_NONE);
  for (;;) {
    const mpv_event_id event = mpv_wait_event(mpv, 30)->event_id;
    if (event == MPV_EVENT_NONE || event == MPV_EVENT_SHUTDOWN) break;
  }
  mpv_terminate_destroy(mpv);
  return 0;
}
