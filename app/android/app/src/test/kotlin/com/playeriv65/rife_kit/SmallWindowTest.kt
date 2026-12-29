package com.playeriv65.rife_kit

import org.junit.Assert.assertEquals
import org.junit.Test

class SmallWindowTest {
  private val told = mutableListOf<Boolean>()
  private val window = SmallWindow { told += byItself }

  @Test
  fun `only what plays goes on in a small window`() {
    assertEquals(false, window.byItself)
    window.film = 1920 to 800
    assertEquals(false, window.byItself) // it is paused
    window.filmPlays = true
    assertEquals(true, window.byItself)
    assertEquals(2.4 to true, 1920 / 800.0 to (window.ratio == 2.39)) // as wide as Android allows
    window.filmPlays = false
    assertEquals(listOf(false, true, false), told)
  }

  @Test
  fun `a video of a page has its own shape`() {
    window.film = 1920 to 1080
    window.pageFilm = 1080 to 1920
    assertEquals(true, window.byItself)
    assertEquals(0.5625, window.ratio, 1e-9)
    window.pageFilm = null
    assertEquals(false, window.byItself)
  }

  @Test
  fun `not where the user does not want it`() {
    window.allowed = false
    window.filmPlays = true
    window.pageFilm = 16 to 9
    assertEquals(false, window.byItself)
    window.allowed = true
    assertEquals(true, window.byItself)
  }
}
