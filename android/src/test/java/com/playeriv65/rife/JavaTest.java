package com.playeriv65.rife;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;

import android.graphics.Bitmap;
import android.hardware.HardwareBuffer;
import java.io.File;
import java.util.List;
import org.junit.Test;

/** That it is written in Java as in the README. */
public class JavaTest {
    private final Bitmap first = new Bitmap(4, 2, Bitmap.Config.ARGB_8888, false), second = new Bitmap(4, 2, Bitmap.Config.ARGB_8888, false);

    @Test
    public void computesWhileTheThreadWaits() throws InterruptedException {
        FakeLibrary library = new FakeLibrary();
        try (Rife rife = new Rife(library, new File("model"), new File("cache"), Rife.Level.QUALITY, null, "event")) {
            int count = 0;
            try (Rife.Frames frames = rife.frames(List.of(new Rife.Frame(first, 0), new Rife.Frame(second, 40_000)), 100)) {
                while (frames.hasNext()) {
                    assertEquals(10_000L * count++, frames.next().getTimeUs());
                }
            }
            assertEquals(5, count);
            Bitmap half = rife.interpolate(first, second);
            assertNotNull(half);
            assertNotNull(rife.interpolate(first, second, 0.25f));
            HardwareBuffer buffer = new HardwareBuffer(4, 2, 35);
            rife.interpolate(new Rife.Frame(buffer, 4, 2, 0), new Rife.Frame(buffer, 4, 2, 40), 0.5f, new HardwareBuffer(4, 2, 1));
        }
        assertEquals(6, library.getIds().size());
        if (!Rife.isSupported()) return;
        Rife.open(new File("build.gradle.kts"), new File("cache")).close();
        Rife.open(new File("build.gradle.kts"), new File("cache"), Rife.Level.SMOOTH).close();
    }
}
