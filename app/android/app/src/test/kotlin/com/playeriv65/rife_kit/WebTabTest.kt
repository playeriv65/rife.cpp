package com.playeriv65.rife_kit

import org.junit.Assert.assertEquals
import org.junit.Test

class WebTabTest {
  @Test
  fun onlyTheSystemIsAnotherOneOnAComputer() = assertEquals(
    "Mozilla/5.0 (X11; Linux x86_64; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/159.0.0.0 Safari/537.36",
    onComputer("Mozilla/5.0 (Linux; Android 16; Phone Build/A1; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/159.0.0.0 Mobile Safari/537.36"),
  )
}
