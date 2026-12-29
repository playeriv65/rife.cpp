package com.playeriv65.rife;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;

import android.graphics.Bitmap;
import android.hardware.HardwareBuffer;
import java.io.File;
import org.junit.Test;

/** That it is written in Java as in the README. */
public class JavaTest {
    private final Bitmap first = new Bitmap(4, 2, Bitmap.Config.ARGB_8888, false), second = new Bitmap(4, 2, Bitmap.Config.ARGB_8888, false);

    @Test
    public void computesWhileTheThreadWaits() throws InterruptedException {
        FakeLibrary library = new FakeLibrary();
        try (Rife rife = new Rife(library, new File("model"), new File("cache"), Rife.Level.QUALITY)) {
            Bitmap half = rife.interpolate(first, second);
            assertNotNull(half);
            assertNotNull(rife.interpolate(first, second, 0.25f));
            HardwareBuffer buffer = new HardwareBuffer(4, 2, 35);
            rife.interpolate(new Rife.Frame(buffer, 4, 2, 0), new Rife.Frame(buffer, 4, 2, 40), 0.5f, new HardwareBuffer(4, 2, 1));
        }
        assertEquals(3, library.getIds().size());
        if (!Rife.isSupported()) return;
        Rife.open(new File("build.gradle.kts"), new File("cache")).close();
        Rife.open(new File("build.gradle.kts"), new File("cache"), Rife.Level.SMOOTH).close();
    }
}
