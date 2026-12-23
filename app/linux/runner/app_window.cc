#include "app_window.h"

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

// A small window without a frame in the corner of the screen, above all others,
// and back.
void set_small(GtkWindow* window, gboolean on, double ratio) {
  static gint x, y, width, height;
  if (on) {
    gtk_window_unmaximize(window);
    gtk_window_get_position(window, &x, &y);
    gtk_window_get_size(window, &width, &height);
    GdkRectangle area;
    GdkWindow* own = gtk_widget_get_window(GTK_WIDGET(window));
    gdk_monitor_get_workarea(
        gdk_display_get_monitor_at_window(gdk_window_get_display(own), own),
        &area);
    const gint wide = MAX(400, area.width / 4), high = (gint)(wide / ratio);
    gtk_window_set_decorated(window, FALSE);
    gtk_window_resize(window, wide, high);
    gtk_window_move(window, area.x + area.width - wide - 24,
                    area.y + area.height - high - 24);
  } else {
    gtk_window_set_decorated(window, TRUE);
    gtk_window_resize(window, width, height);
    gtk_window_move(window, x, y);
  }
  gtk_window_set_keep_above(window, on);
}

FlMethodResponse* respond(FlView* view, GdkWindow*& area, FlMethodCall* call) {
  GtkWidget* widget = GTK_WIDGET(view);
  GtkWindow* window = GTK_WINDOW(gtk_widget_get_toplevel(widget));
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;
  if (!strcmp(method, "createPicture")) {
#ifdef GDK_WINDOWING_X11
    if (GDK_IS_X11_DISPLAY(gtk_widget_get_display(widget))) {
      if (!area) area = create(widget);
      result = fl_value_new_int(GDK_WINDOW_XID(area));
    }
#endif
    // Without a result: a system on which a program cannot show its picture in
    // the window of another one.
  } else if (!strcmp(method, "placePicture")) {
    gint x, y;
    gtk_widget_translate_coordinates(
        widget, gtk_widget_get_toplevel(widget),
        fl_value_get_int(fl_value_get_list_value(arguments, 0)),
        fl_value_get_int(fl_value_get_list_value(arguments, 1)), &x, &y);
    gdk_window_move_resize(
        area, x, y, fl_value_get_int(fl_value_get_list_value(arguments, 2)),
        fl_value_get_int(fl_value_get_list_value(arguments, 3)));
    gdk_window_show(area);  // and above the others
  } else if (!strcmp(method, "hidePicture")) {
    gdk_window_hide(area);
  } else if (!strcmp(method, "setFullScreen")) {
    if (fl_value_get_bool(arguments)) {
      gtk_window_fullscreen(window);
    } else {
      gtk_window_unfullscreen(window);
    }
  } else if (!strcmp(method, "setSmall")) {
    const gboolean on = fl_value_get_type(arguments) == FL_VALUE_TYPE_FLOAT;
    set_small(window, on, on ? fl_value_get_float(arguments) : 0);
  } else if (!strcmp(method, "setOnTop")) {
    gtk_window_set_keep_above(window, fl_value_get_bool(arguments));
  } else if (!strcmp(method, "copyPicture")) {
    const int width = fl_value_get_int(fl_value_get_list_value(arguments, 0));
    const int height = fl_value_get_int(fl_value_get_list_value(arguments, 1));
    FlValue* pixels = fl_value_get_list_value(arguments, 2);
    g_autoptr(GBytes) bytes = g_bytes_new(fl_value_get_uint8_list(pixels),
                                          fl_value_get_length(pixels));
    g_autoptr(GdkPixbuf) picture = gdk_pixbuf_new_from_bytes(
        bytes, GDK_COLORSPACE_RGB, TRUE, 8, width, height, 4 * width);
    gtk_clipboard_set_image(
        gtk_widget_get_clipboard(widget, GDK_SELECTION_CLIPBOARD), picture);
    result = fl_value_new_bool(TRUE);
  } else if (!strcmp(method, "drag")) {
    GdkDevice* mouse = gdk_seat_get_pointer(
        gdk_display_get_default_seat(gtk_widget_get_display(widget)));
    gint x, y;
    gdk_device_get_position(mouse, nullptr, &x, &y);
    gtk_window_begin_move_drag(window, 1, x, y, GDK_CURRENT_TIME);
  } else if (!strcmp(method, "setTitle")) {
    GtkWidget* bar = gtk_window_get_titlebar(window);
    const gchar* title = fl_value_get_string(arguments);
    gtk_window_set_title(window, title);
    if (bar) gtk_header_bar_set_title(GTK_HEADER_BAR(bar), title);
  } else if (!strcmp(method, "setDark")) {
    GtkSettings* settings = gtk_widget_get_settings(widget);
    if (fl_value_get_bool(arguments)) {
      g_object_set(settings, "gtk-application-prefer-dark-theme", TRUE, nullptr);
    } else {
      gtk_settings_reset_property(settings, "gtk-application-prefer-dark-theme");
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

void app_window_register(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "app_window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, view,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(view), "app_window", channel, g_object_unref);
}
