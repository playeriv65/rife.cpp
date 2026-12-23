import android.view.SurfaceControl;
import java.io.InputStream;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Makes a layer above everything on the phone's screen for play.cpp. app_process runs it as the user of adb, who may do that. */
public class Show {
  static native int play(SurfaceControl layer, int width, int height, String[] args);

  public static void main(String[] args) throws Exception {
    System.load(System.getenv("SHOW_DIR") + "/libshow.so");
    InputStream size = Runtime.getRuntime().exec(new String[] {"wm", "size"}).getInputStream();
    Matcher m = Pattern.compile("(\\d+)x(\\d+)").matcher(new String(size.readAllBytes()));
    m.find();
    SurfaceControl layer = new SurfaceControl.Builder().setName("rife").build();
    SurfaceControl.Transaction t = new SurfaceControl.Transaction();
    SurfaceControl.Transaction.class.getMethod("setLayerStack", SurfaceControl.class, int.class).invoke(t, layer, 0);
    t.setLayer(layer, 0x7ffffff0).setVisibility(layer, true).apply();
    int code = play(layer, Integer.parseInt(m.group(1)), Integer.parseInt(m.group(2)), args);
    new SurfaceControl.Transaction().setVisibility(layer, false).apply();
    layer.release();
    System.exit(code);
  }
}
