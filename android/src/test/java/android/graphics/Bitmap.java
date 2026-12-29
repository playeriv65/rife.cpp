package android.graphics;

import java.nio.ByteBuffer;

/** Stand-in for tests on a computer: pixels with the colours multiplied by the opacity, as Android's. */
public final class Bitmap {
    public enum Config { ARGB_8888, RGB_565 }

    public final ByteBuffer pixels;
    public final Config config;
    private final int width, height;
    private final boolean alpha;
    private int generation = 1;
    private boolean recycled;

    public Bitmap(int width, int height, Config config, boolean alpha) {
        this.width = width;
        this.height = height;
        this.config = config;
        this.alpha = alpha;
        pixels = ByteBuffer.allocateDirect(4 * width * height);
    }

    public static Bitmap createBitmap(int width, int height, Config config, boolean alpha, ColorSpace space) {
        return new Bitmap(width, height, config, alpha);
    }

    public Bitmap copy(Config config, boolean mutable) {
        Bitmap to = new Bitmap(width, height, config, alpha);
        to.pixels.duplicate().put(pixels.duplicate());
        return to;
    }

    public int at(int x, int y, int channel) { return pixels.get(4 * (y * width + x) + channel) & 255; }
    public void set(int x, int y, int channel, int value) { pixels.put(4 * (y * width + x) + channel, (byte) value); }

    /** Also what unlocking its pixels does, though they were only read. */
    public void changed() { ++generation; }
    public int getGenerationId() { return generation; }
    public int getWidth() { return width; }
    public int getHeight() { return height; }
    public Config getConfig() { return config; }
    public boolean hasAlpha() { return alpha; }
    public ColorSpace getColorSpace() { return null; }
    public boolean isRecycled() { return recycled; }
    public void recycle() { recycled = true; }
}
