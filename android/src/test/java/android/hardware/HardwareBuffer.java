package android.hardware;

/** Stand-in for tests on a computer. */
public final class HardwareBuffer {
    public static final int RGBA_1010102 = 43;
    public static final int RGBA_8888 = 1;
    public static final long USAGE_GPU_DATA_BUFFER = 1 << 24, USAGE_GPU_SAMPLED_IMAGE = 1 << 8;
    private boolean closed;
    private final int width, height, format;

    public HardwareBuffer(int width, int height, int format) {
        this.width = width;
        this.height = height;
        this.format = format;
    }

    public static HardwareBuffer create(int width, int height, int format, int layers, long usage) { return new HardwareBuffer(width, height, format); }
    public void close() { closed = true; }
    public boolean isClosed() { return closed; }
    public int getWidth() { return width; }
    public int getHeight() { return height; }
    public int getFormat() { return format; }
}
