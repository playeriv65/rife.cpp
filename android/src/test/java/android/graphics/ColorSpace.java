package android.graphics;

/** Stand-in for tests on a computer. */
public class ColorSpace {
    public enum Named { SRGB }

    public static ColorSpace get(Named name) { return new ColorSpace(); }
}
