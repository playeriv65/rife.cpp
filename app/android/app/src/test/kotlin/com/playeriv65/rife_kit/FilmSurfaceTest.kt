package com.playeriv65.rife_kit

import org.junit.Assert.assertEquals
import org.junit.Test

class FilmSurfaceTest {
  private fun of(width: Int, height: Int, film: Pair<Int, Int>) = filmSurface(width, height, film.first, film.second)

  @Test fun `a film is drawn with its own pixels, or as on a screen of 1080 lines`() {
    val wide = 2772 to 1272 // a phone held sideways
    assertEquals(2354 to 1080, of(2772, 1272, 1920 to 1080)) // the film in it: 1920 x 1080
    assertEquals(2354 to 1080, of(2772, 1272, 1280 to 720)) // its words would be hard to read with 720 lines
    assertEquals(1920 to 881, of(2772, 1272, 1920 to 800))
    assertEquals(1080 to 2354, of(1272, 2772, 1080 to 1920))
    assertEquals(1920 to 1282, of(3200, 2136, 1920 to 1080)) // a tablet
    assertEquals(1440 to 1080, of(1440, 1080, 640 to 480))
    assertEquals(wide, of(2772, 1272, 3840 to 2160)) // nothing of it is lost
    assertEquals(2560 to 1709, of(3200, 2136, 2560 to 1440))
  }

  @Test fun `what is small or not known has the pixels of the screen`() {
    assertEquals(1272 to 2772, of(1272, 2772, 1920 to 1080)) // upright, the film is 1272 wide
    assertEquals(640 to 360, of(640, 360, 1920 to 1080)) // picture in picture
    assertEquals(2772 to 1272, of(2772, 1272, 0 to 0))
    assertEquals(0 to 0, of(0, 0, 1920 to 1080))
  }

  @Test fun `no line of the page shows beside a film`() {
    val room = 1272 to 2176
    assertEquals(listOf(0, 729, 1272, 718), FilmPlace(0.0, 730.53, 1271.98, 714.94, "contain").pixels(room))
    assertEquals(listOf(-3, 9, 101, 52), FilmPlace(-3.0, 10.0, 100.0, 50.0, "fill").pixels(room))
    assertEquals(listOf(0, 0, 1272, 2176), FilmPlace(0.0, 0.0, 1272.0, 2176.0, "contain").pixels(room))
  }
}
