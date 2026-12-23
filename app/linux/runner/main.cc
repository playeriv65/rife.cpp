#include <gdk/gdk.h>

#include "my_application.h"

int main(int argc, char** argv) {
  // On Wayland no program can show its picture in the window of another one, as
  // the player does; there GTK takes XWayland.
  gdk_set_allowed_backends("x11,*");
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
