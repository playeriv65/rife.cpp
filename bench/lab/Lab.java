package rifecpp.lab;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.Uri;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Bundle;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;
import android.view.View;
import android.view.WindowManager;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Runs the cases of a list one after the other, each as a process of its own with a time limit, and never touches the GPU itself: a driver that crashes or hangs costs
 * one case. After every case its output and a line in results.jsonl are on the disk. The list is an asset (bench/README.md).
 */
public class Lab extends Activity {
  private static final String TAG = "rifelab";
  private static final int DEFAULT_MINUTES = 40;

  private final Map<String, Boolean> right = new HashMap<>();
  private String way = ""; // what `--as` gets in the cases after `picture`: nothing, or the first way that made the right picture where the usual one did not
  private File out;
  private long begun, end;
  private boolean soak;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    Intent intent = getIntent();
    int scenario = intent.getIntExtra("scenario", 1);
    String list = scenario == 3 ? "search.txt" : scenario == 2 ? "prove.txt" : "cases.txt";
    begun = SystemClock.elapsedRealtime();
    soak = getPackageName().equals("rifecpp.soak");
    if (soak) getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    // Reserve five seconds to kill a stuck process and write the last result.
    end = begun + (soak ? 595_000L : intent.getIntExtra("minutes", DEFAULT_MINUTES) * 60_000L);
    new Thread(() -> {
      try {
        work(intent.getStringExtra("list") == null ? list : intent.getStringExtra("list"), intent.getStringExtra("only"));
      } catch (Exception e) {
        Log.e(TAG, "the lab itself failed", e);
        note("lab_failed.txt", Log.getStackTraceString(e));
      }
      hand_over(intent.getData());
      Log.i(TAG, "done");
      runOnUiThread(this::finishAndRemoveTask);
    }).start();
  }

  private void work(String list, String only) throws Exception {
    out = new File(getExternalFilesDir(null), "lab");
    delete(out);
    if (!out.mkdirs()) throw new IOException("cannot make " + out);
    for (String name : getAssets().list("")) {
      if (!name.matches(".*\\.(gguf|bin)")) continue;
      try (InputStream from = getAssets().open(name)) {
        Files.copy(from, new File(getFilesDir(), name).toPath(), StandardCopyOption.REPLACE_EXISTING);
      }
    }
    File cases = new File(getFilesDir(), "list"); // InputStream.readAllBytes is from Android 13 on
    try (InputStream from = getAssets().open(list)) {
      Files.copy(from, cases.toPath(), StandardCopyOption.REPLACE_EXISTING);
    }
    String text = read(cases);
    Thread watch = new Thread(this::watch);
    watch.setDaemon(true);
    watch.start();
    try {
      for (String line : text.split("\n")) {
        if (line.trim().isEmpty() || line.startsWith("#")) continue;
        String[] c = line.split("\\|", 5);
        String name = c[0].trim();
        if (only == null || name.matches(only)) run(name, Integer.parseInt(c[1].trim()), Integer.parseInt(c[2].trim()), c[3].trim(), c[4].trim());
      }
    } finally {
      watch.interrupt();
    }
  }

  /** limit: s, 0 for all that is left. pause: s before it, up to four times as long while the phone is hot. needs: what earlier cases must have done */
  private void run(String name, int limit, int pause, String needs, String command) throws Exception {
    JSONObject r = new JSONObject().put("case", name).put("command", command);
    String why = unmet(needs);
    long left = (end - SystemClock.elapsedRealtime()) / 1000 - 4 * pause;
    if (why == null && left < (soak ? limit : Math.max(limit, 60))) why = "no time left";
    if (why != null) {
      line(r.put("skipped", why));
      return;
    }
    for (int i = 0; i < 4 && (i == 0 || heat() >= PowerManager.THERMAL_STATUS_MODERATE); i++) Thread.sleep(pause * 1000L);
    int seconds = limit == 0 ? (int) ((end - SystemClock.elapsedRealtime()) / 1000) : limit;
    File log = new File(out, name + ".log");
    r.put("at_s", since()).put("before", state());
    line(new JSONObject().put("begins", name).put("at_s", since()));
    // ./ is the folder of the programs, which Android unpacks as lib<name>.so; {left}: s that a case without a limit may work
    List<String> words = new ArrayList<>();
    for (String w : command.replace("{way,}", way.isEmpty() ? "" : way + ",").replace("{way}", way.isEmpty() ? "" : "--as " + way).split(" +"))
      words.add(w.replace("{left}", String.valueOf(seconds - 30)).replace("{out}", out.getPath()));
    long from = SystemClock.elapsedRealtime();
    String clock = new java.text.SimpleDateFormat("MM-dd HH:mm:ss.SSS", java.util.Locale.US).format(new java.util.Date());
    boolean ended, gone;
    int status;
    if (words.get(0).equals("webview")) {
      status = web(words.get(1), log, seconds);
      ended = gone = status >= 0;
    } else {
      words.set(0, getApplicationInfo().nativeLibraryDir + "/lib" + words.get(0) + ".so");
      ProcessBuilder b = new ProcessBuilder(words).directory(getFilesDir()).redirectErrorStream(true).redirectOutput(log);
      b.environment().put("XDG_CACHE_HOME", getCacheDir().getPath());
      b.environment().put("LD_PRELOAD", getApplicationInfo().nativeLibraryDir + "/libguard.so");
      b.environment().put("HOME", getFilesDir().getPath());
      b.environment().put("ADSP_LIBRARY_PATH", getApplicationInfo().nativeLibraryDir);
      Process p = b.start();
      ended = p.waitFor(seconds, TimeUnit.SECONDS);
      if (!ended) kill(p);
      // A process that the kernel's driver holds may stay for ever: the next case starts all the same
      gone = ended || p.waitFor(soak ? 1 : 10, TimeUnit.SECONDS);
      status = gone ? p.exitValue() : -1;
    }
    boolean good = ended && status == 0;
    right.put(name, good);
    if (good && name.startsWith("else_")) {
      way = command.replaceAll(".*--as (\\S+).*", "$1");
      right.put("picture", true);
      right.put("usual", false);
    } else if (name.equals("picture")) {
      right.put("usual", good);
    }
    r.put("way", way);
    r.put("seconds", (SystemClock.elapsedRealtime() - from) / 1e3).put("exit", status).put("signal", status > 128 ? status - 128 : 0);
    r.put("timed_out", !ended).put("gone", gone).put("after", state());
    if (!good) {
      String[] said = read(log).split("\n");
      r.put("last_line", said[said.length - 1]);
      logcat(name, clock);
    }
    line(r);
    // Once more into the system's log, which Test Lab reads all the time: the files are lost if the phone restarts
    for (String said : read(log).split("\n")) {
      if (!said.startsWith("{\"samples")) Log.i(TAG, name + ": " + said.substring(0, Math.min(said.length(), 3500)));
    }
  }

  /** A page in the process of Web.java. Returns its status, 1 if the process died, -1 if the time was over */
  private int web(String page, File log, int seconds) throws Exception {
    log.createNewFile();
    startActivity(new Intent(this, Web.class).putExtra("page", page).putExtra("log", log.getPath()));
    boolean seen = false;
    for (long until = SystemClock.elapsedRealtime() + seconds * 1000L; SystemClock.elapsedRealtime() < until; Thread.sleep(200)) {
      for (int status = 0; status < 2; status++) if (new File(log.getPath() + "." + status).delete()) return status;
      int pid = pid_of_web();
      if (seen && pid == 0) return 1;
      seen |= pid != 0;
    }
    if (pid_of_web() != 0) android.os.Process.killProcess(pid_of_web());
    return -1;
  }

  private int pid_of_web() {
    for (android.app.ActivityManager.RunningAppProcessInfo p : ((android.app.ActivityManager) getSystemService(Context.ACTIVITY_SERVICE)).getRunningAppProcesses())
      if (p.processName.endsWith(":web")) return p.pid;
    return 0;
  }

  /** Android's destroyForcibly only asks (SIGTERM), and a program that waits for a driver does not hear that */
  private static void kill(Process p) {
    java.util.regex.Matcher pid = java.util.regex.Pattern.compile("pid=(\\d+)").matcher(p.toString());
    if (pid.find()) android.os.Process.sendSignal(Integer.parseInt(pid.group(1)), android.os.Process.SIGNAL_KILL);
    p.destroyForcibly();
  }

  /** needs: "a, !b, c~text": a ended well, b did not, the output of c has this text. Returns what is not so */
  private String unmet(String needs) throws IOException {
    for (String need : needs.split(",")) {
      need = need.trim();
      if (need.isEmpty()) continue;
      boolean not = need.startsWith("!");
      String[] n = (not ? need.substring(1) : need).split("~", 2);
      if (!right.containsKey(n[0])) return n[0] + " did not run";
      boolean is = n.length == 1 ? right.get(n[0]) : read(new File(out, n[0] + ".log")).contains(n[1]);
      if (is == not) return "not so: " + need;
    }
    return null;
  }

  /** How hot the system says it is; Android 9 does not say */
  private int heat() {
    if (Build.VERSION.SDK_INT < 29) return 0;
    return ((PowerManager) getSystemService(Context.POWER_SERVICE)).getCurrentThermalStatus();
  }

  private JSONObject state() throws JSONException {
    Intent battery = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
    PowerManager power = (PowerManager) getSystemService(Context.POWER_SERVICE);
    JSONObject s = new JSONObject();
    if (battery != null) s.put("battery_c", battery.getIntExtra("temperature", 0) / 10.0).put("percent", battery.getIntExtra("level", 0))
        .put("mv", battery.getIntExtra("voltage", 0)).put("plugged", battery.getIntExtra("plugged", 0) != 0);
    // Into or out of the battery: the power of the phone only where nothing charges it
    BatteryManager meter = (BatteryManager) getSystemService(Context.BATTERY_SERVICE);
    s.put("ua", meter.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW));
    s.put("thermal_status", heat());
    if (Build.VERSION.SDK_INT >= 30) {
      float headroom = power.getThermalHeadroom(0); // 1: the system begins to throttle severely; NaN where it is not known
      if (!Float.isNaN(headroom) && !Float.isInfinite(headroom)) s.put("headroom", headroom);
    }
    return s;
  }

  /** Every 10 s: temperature and battery current, and the clock of the GPU from the files that some phones let an app read */
  private void watch() {
    String[] clocks = {
      "/sys/kernel/gpu/gpu_clock", "/sys/class/misc/mali0/device/cur_freq", "/sys/class/misc/mali0/device/clock", "/sys/class/kgsl/kgsl-3d0/gpuclk",
      "/proc/gpufreqv2/gpufreq_status", "/sys/kernel/ged/hal/current_freqency", "/sys/devices/platform/mali/clock"
    };
    try {
      while (true) {
        JSONObject s = state().put("s", since());
        for (String path : clocks) {
          try {
            s.put(path, new String(Files.readAllBytes(new File(path).toPath()), StandardCharsets.UTF_8).trim());
          } catch (IOException | SecurityException e) {
            // not on this phone, or not for an app
          }
        }
        append("watch.jsonl", s.toString());
        Thread.sleep(10_000);
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } catch (JSONException e) {
      Log.w(TAG, e);
    }
  }

  private void logcat(String name, String since) throws IOException, InterruptedException {
    Process p = new ProcessBuilder("logcat", "-d", "-v", "threadtime", "-T", since).redirectErrorStream(true).redirectOutput(new File(out, name + ".logcat")).start();
    if (!p.waitFor(soak ? 1 : 10, TimeUnit.SECONDS)) p.destroyForcibly();
  }

  private double since() {
    return (SystemClock.elapsedRealtime() - begun) / 1e3;
  }

  private void line(JSONObject r) {
    Log.i(TAG, r.toString());
    append("results.jsonl", r.toString());
  }

  private void note(String file, String text) {
    if (out != null) append(file, text);
  }

  private synchronized void append(String file, String text) {
    try (FileOutputStream f = new FileOutputStream(new File(out, file), true)) {
      f.write((text + "\n").getBytes(StandardCharsets.UTF_8));
      f.getFD().sync();
    } catch (IOException e) {
      Log.e(TAG, file, e);
    }
  }

  private static String read(File f) throws IOException {
    return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
  }

  private static void delete(File f) {
    File[] inside = f.listFiles();
    if (inside != null) for (File g : inside) delete(g);
    f.delete();
  }

  /** Test Lab fetches the file that it names; the texts once more, in case the folder cannot be read */
  private void hand_over(Uri to) {
    if (to == null || out == null) return;
    try (OutputStream o = getContentResolver().openOutputStream(to)) {
      for (File f : out.listFiles()) {
        if (!f.getName().matches(".*\\.(log|jsonl|logcat|txt)")) continue;
        o.write(("==> " + f.getName() + "\n").getBytes(StandardCharsets.UTF_8));
        Files.copy(f.toPath(), o);
      }
    } catch (Exception e) {
      Log.e(TAG, "results for Test Lab", e);
    }
  }
}
