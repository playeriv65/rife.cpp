package android.hardware;

/** Stand-in for tests on a computer. */
public final class HardwareBuffer {
    public static final int RGBA_1010102 = 43;
    private final int width, height, format;

    public HardwareBuffer(int width, int height, int format) {
        this.width = width;
        this.height = height;
        this.format = format;
    }

    public int getWidth() { return width; }
    public int getHeight() { return height; }
    public int getFormat() { return format; }
}
