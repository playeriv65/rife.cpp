package rifecpp.lab;

import android.app.Activity;
import android.content.pm.PackageInfo;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.PixelCopy;
import android.view.WindowManager;
import android.webkit.ConsoleMessage;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import org.json.JSONException;
import org.json.JSONObject;

/** A page of the package in a WebView, in a process of its own that Lab may kill. The page is on https, or it would have no WebGPU; nothing comes from the network */
public class Web extends Activity {
  private static final String HOST = "lab.invalid";
  private static final Map<String, String> TYPES = Map.of("html", "text/html", "js", "text/javascript", "wasm", "application/wasm", "gguf", "application/octet-stream");

  private File log;
  private WebView view;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    log = new File(getIntent().getStringExtra("log"));
    view = new WebView(this);
    view.getSettings().setJavaScriptEnabled(true);
    view.getSettings().setDomStorageEnabled(true);
    view.addJavascriptInterface(this, "lab");
    view.setWebViewClient(new WebViewClient() {
      @Override
      public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest r) {
        String path = r.getUrl().getPath().substring(1);
        try {
          String type = TYPES.get(path.substring(path.lastIndexOf('.') + 1));
          return new WebResourceResponse(type, "text/html".equals(type) ? "utf-8" : null, getAssets().open(path));
        } catch (IOException e) {
          return new WebResourceResponse("text/plain", "utf-8", HttpURLConnection.HTTP_NOT_FOUND, "not in the package", Map.of(), null);
        }
      }

      @Override
      public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail how) {
        say("{\"renderer\": \"" + (how.didCrash() ? "crashed" : "killed by the system") + "\"}");
        end(1);
        return true;
      }
    });
    view.setWebChromeClient(new WebChromeClient() {
      @Override
      public boolean onConsoleMessage(ConsoleMessage m) {
        say(m.messageLevel() + ": " + m.message());
        return true;
      }
    });
    setContentView(view);
    view.post(() -> {
      try {
        PackageInfo p = WebView.getCurrentWebViewPackage();
        say(new JSONObject().put("webview", p.packageName).put("version", p.versionName).put("accelerated", view.isHardwareAccelerated()).toString());
      } catch (JSONException e) {
        say(e.toString());
      }
      view.loadUrl("https://" + HOST + "/" + getIntent().getStringExtra("page"));
    });
  }

  @JavascriptInterface
  public void say(String text) {
    try (FileOutputStream f = new FileOutputStream(log, true)) {
      f.write((text + "\n").getBytes(StandardCharsets.UTF_8));
      f.getFD().sync();
    } catch (IOException e) {
      Log.e("rifelab", "web", e);
    }
  }

  /** The page is ready: what the screen shows goes beside the log, then this process ends */
  @JavascriptInterface
  public void done(int status) {
    runOnUiThread(() -> {
      Bitmap seen = Bitmap.createBitmap(view.getWidth(), view.getHeight(), Bitmap.Config.ARGB_8888);
      PixelCopy.request(getWindow(), seen, result -> {
        try (FileOutputStream f = new FileOutputStream(log.getPath().replace(".log", ".png"))) {
          seen.compress(Bitmap.CompressFormat.PNG, 100, f);
        } catch (IOException e) {
          say(e.toString());
        }
        end(status);
      }, new Handler(Looper.getMainLooper()));
    });
  }

  private void end(int status) {
    try {
      new File(log.getPath() + "." + status).createNewFile();
    } catch (IOException e) {
      say(e.toString());
    }
    finishAndRemoveTask();
    System.exit(status);
  }
}
