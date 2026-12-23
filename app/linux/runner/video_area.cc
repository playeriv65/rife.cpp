#include "video_area.h"

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>

namespace {

GdkWindow* create(GtkWidget* view) {
  GdkWindowAttr attributes = {};
  attributes.window_type = GDK_WINDOW_CHILD;
  attributes.wclass = GDK_INPUT_OUTPUT;
  attributes.width = attributes.height = 1;
  GdkWindow* area = gdk_window_new(
      gtk_widget_get_window(gtk_widget_get_toplevel(view)), &attributes, 0);
  const GdkRGBA black = {0, 0, 0, 1};
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS  // meant for widgets that draw themselves
  gdk_window_set_background_rgba(area, &black);
  G_GNUC_END_IGNORE_DEPRECATIONS
  // An empty input shape also holds for the windows inside.
  cairo_region_t* nothing = cairo_region_create();
  gdk_window_input_shape_combine_region(area, nothing, 0, 0);
  cairo_region_destroy(nothing);
  return area;
}

FlMethodResponse* respond(FlView* view, GdkWindow*& area, FlMethodCall* call) {
  GtkWidget* widget = GTK_WIDGET(view);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;
  if (!strcmp(method, "create")) {
#ifdef GDK_WINDOWING_X11
    if (GDK_IS_X11_DISPLAY(gtk_widget_get_display(widget))) {
      if (!area) area = create(widget);
      result = fl_value_new_int(GDK_WINDOW_XID(area));
    }
#endif
    // Without a result: a system on which a program cannot show its picture in
    // the window of another one.
  } else if (!strcmp(method, "place")) {
    gint x, y;
    gtk_widget_translate_coordinates(
        widget, gtk_widget_get_toplevel(widget),
        fl_value_get_int(fl_value_get_list_value(arguments, 0)),
        fl_value_get_int(fl_value_get_list_value(arguments, 1)), &x, &y);
    gdk_window_move_resize(
        area, x, y, fl_value_get_int(fl_value_get_list_value(arguments, 2)),
        fl_value_get_int(fl_value_get_list_value(arguments, 3)));
    gdk_window_show(area);  // and above the others
  } else if (!strcmp(method, "hide")) {
    gdk_window_hide(area);
  } else if (!strcmp(method, "setFullScreen")) {
    GtkWindow* window = GTK_WINDOW(gtk_widget_get_toplevel(widget));
    if (fl_value_get_bool(arguments)) {
      gtk_window_fullscreen(window);
    } else {
      gtk_window_unfullscreen(window);
    }
  } else {
    return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* call,
                    gpointer view) {
  static GdkWindow* area = nullptr;
  g_autoptr(FlMethodResponse) response = respond(FL_VIEW(view), area, call);
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

void video_area_register(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "video_area",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, view,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(view), "video_area", channel, g_object_unref);
}
