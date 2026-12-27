import android.graphics.ImageFormat;
import android.hardware.HardwareBuffer;
import android.media.Image;
import android.media.ImageReader;
import android.view.Surface;
import java.io.FileOutputStream;
import java.util.Arrays;

/**
 * The mpv of the app on a phone without a window: the surface that it draws on is an ImageReader, so the color space and every value that the system would get can
 * be read. pixels.py starts it with app_process:
 * hdr (what the screen can show), width, height, frames to pass over, frames to write, their file, then options of mpv: name, value, name ...
 */
public class Pixels {
  static native String start(Surface surface, String hdr, int width, int height, String[] options);

  /** Its values, 4 bytes for a pixel, without what is between the rows. */
  static native byte[] read(HardwareBuffer buffer);

  public static void main(String[] args) throws Exception {
    System.load(System.getenv("PIXELS_DIR") + "/libmpv_host.so");
    System.load(System.getenv("PIXELS_DIR") + "/libpixels.so");
    int width = Integer.parseInt(args[1]), height = Integer.parseInt(args[2]), before = Integer.parseInt(args[3]), wanted = Integer.parseInt(args[4]);
    // Takes buffers of any format; one of those with a name for apps would refuse 10 bits
    ImageReader reader = ImageReader.newInstance(width, height, ImageFormat.PRIVATE, 3, HardwareBuffer.USAGE_CPU_READ_OFTEN);
    String wrong = start(reader.getSurface(), args[0], width, height, Arrays.copyOfRange(args, 6, args.length));
    if (wrong != null) end(wrong, 1);
    int space = -1;
    long until = System.currentTimeMillis() + 60000;
    try (FileOutputStream file = new FileOutputStream(args[5])) {
      for (int n = 0; n < before + wanted; ) {
        if (System.currentTimeMillis() > until) end("error: only " + n + " frames came", 1);
        Image image = reader.acquireNextImage();
        if (image == null) {
          Thread.sleep(1);
          continue;
        }
        try (HardwareBuffer buffer = image.getHardwareBuffer()) {
          if (image.getDataSpace() != space) System.out.printf("frame %d: data space 0x%x, format %d%n", n, space = image.getDataSpace(), buffer.getFormat());
          if (n++ >= before) {
            System.out.printf("time %d%n", image.getTimestamp());
            file.write(read(buffer));
          }
        }
        image.close();
      }
    }
    end("done", 0);
  }

  static void end(String text, int code) {
    System.out.println(text);
    System.out.flush();
    Runtime.getRuntime().halt(code);
  }
}
