package rifecpp.bench;

import android.app.Activity;
import android.os.Bundle;
import android.view.WindowManager;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;

/** `bench` as an ordinary app: what the system lets one do. Options in the extra "options", output in files/bench.log. */
public class Bench extends Activity {
  static native void run(String folder, String[] options);

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    System.loadLibrary("rifetest");
    String options = getIntent().getStringExtra("options");
    new Thread(() -> {
      try {
        for (String name : new String[] {"model.gguf", "clip.bin"}) {
          File to = new File(getFilesDir(), name);
          if (to.exists()) continue;
          try (InputStream from = getAssets().open(name)) {
            Files.copy(from, to.toPath(), StandardCopyOption.REPLACE_EXISTING);
          }
        }
      } catch (IOException e) {
        throw new RuntimeException(e);
      }
      run(getFilesDir().getPath(), options == null ? new String[0] : options.split(" "));
      runOnUiThread(this::finishAndRemoveTask);
    }).start();
  }
}
