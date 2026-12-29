package android.os;

public class Build {
    public static final String FINGERPRINT = "test";

    public static class VERSION {
        public static final int SDK_INT = Integer.getInteger("rife.sdk", 31);
    }

    public static class VERSION_CODES {
        public static final int S = 31;
    }
}
