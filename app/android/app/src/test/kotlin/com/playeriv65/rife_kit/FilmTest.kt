package com.playeriv65.rife_kit

import java.io.ByteArrayOutputStream
import java.io.OutputStream
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FilmTest {
  private val clock = PageClock(10.0, 1000.0, 1.5, true)

  @Test fun `the page's time goes on by itself`() {
    assertEquals(13.0, clock.now(3000.0), 1e-9)
    assertEquals(10.0, clock.copy(runs = false).now(3000.0), 1e-9)
  }

  @Test fun `a jump is told from a late message`() {
    assertFalse(clock.jumps(PageClock(12.9, 3000.0, 1.0, false)))
    assertTrue(clock.jumps(PageClock(4.0, 3000.0, 1.5, true)))
  }

  /** A player that stands still between two frames and begins [off] s ahead: where it is after 6 s. */
  private fun followed(off: Double): Double {
    val follower = Follower()
    var player = 5 + off
    var speed = 1.0
    repeat(60) { n ->
      player += 0.1 * speed
      speed = follower.speed((player * 60).toInt() / 60.0, 5 + 0.1 * (n + 1))!!
      assertTrue(speed in 0.95..1.05)
    }
    return player - 11
  }

  @Test fun `the player comes into step and stays`() {
    for (off in listOf(0.2, -0.2, 0.05, 0.0)) assertEquals(0.008, followed(off), 0.013)
  }

  @Test fun `too far away it has to jump`() {
    val follower = Follower()
    repeat(4) { follower.speed(6.0, 5.0) }
    assertNull(follower.speed(6.0, 5.0))
  }

  private val one = byteArrayOf(1)
  private val two = byteArrayOf(2)

  private fun part(start: Double, end: Double, key: Boolean, bytes: ByteArray, offset: Double = 0.0) = FilmParts.Part(start, end, key, offset, false, bytes)

  private fun parts() = FilmParts().apply {
    begin(byteArrayOf(9))
    add(part(0.0, 2.0, true, one))
    add(part(2.0, 4.0, false, two))
    add(part(4.0, 6.0, true, byteArrayOf(3)))
  }

  @Test fun `it begins with the picture that needs no other`() {
    assertEquals(0.0, parts().from(3.0)!!.start, 0.0)
    assertEquals(4.0, parts().from(4.0)!!.start, 0.0)
    assertNull(parts().from(6.5))
  }

  @Test fun `the stream goes on as the page gets it`() {
    val parts = parts()
    val out = ByteArrayOutputStream()
    val writes = thread { parts.write(parts.from(3.0)!!, out) {} }
    Thread.sleep(50)
    parts.add(part(6.0, 8.0, true, byteArrayOf(4)))
    Thread.sleep(50)
    parts.close()
    writes.join()
    assertEquals(listOf<Byte>(9, 1, 2, 3, 4), out.toByteArray().toList())
  }

  @Test fun `another quality ends it and says where`() {
    val parts = parts()
    parts.begin(byteArrayOf(8))
    parts.add(part(6.0, 8.0, true, byteArrayOf(4)))
    var end = 0.0
    parts.write(parts.from(4.0)!!, OutputStream.nullOutputStream()) { end = it }
    assertEquals(6.0, end, 0.0)
    assertEquals(6.0, parts.from(7.0)!!.start, 0.0)
  }

  @Test fun `the oldest go first`() {
    val parts = FilmParts(2)
    for (n in 0..3) parts.add(part(2.0 * n, 2.0 * n + 2, true, one))
    assertNull(parts.from(1.0))
    assertEquals(4.0, parts.from(5.0)!!.start, 0.0)
  }

  @Test fun `pieces that the page puts elsewhere are another stream`() {
    val parts = parts()
    parts.add(part(6.0, 8.0, true, byteArrayOf(4), offset = 6.0))
    val out = ByteArrayOutputStream()
    var end = 0.0
    parts.write(parts.from(4.0)!!, out) { end = it }
    assertEquals(listOf<Byte>(9, 3), out.toByteArray().toList())
    assertEquals(6.0, end, 0.0)
  }
}
