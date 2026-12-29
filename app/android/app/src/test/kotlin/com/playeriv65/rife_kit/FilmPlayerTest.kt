package com.playeriv65.rife_kit

import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.util.PriorityQueue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A page and a player that are not there, with a clock that goes only when the test says so. */
private class Bench(var opens: Double = 200.0, first: FilmSettings? = SETTINGS) : Works, Mpv {
  private class Work(val at: Double, val n: Int, val what: () -> Unit)

  override var now = 1000.0
  private val waiting = PriorityQueue<Work>(compareBy({ it.at }, { it.n }))
  private var count = 0

  override fun later(ms: Long, work: () -> Unit) {
    waiting += Work(now + ms, ++count, work)
  }

  fun pass(ms: Double) {
    val until = now + ms
    while (waiting.isNotEmpty() && waiting.peek()!!.at <= until) waiting.poll()!!.run {
      now = maxOf(now, at)
      what()
    }
    now = until
  }

  // mpv: a film is there `opens` ms after it was asked for, and so is the picture of a jump
  val commands = mutableListOf<String>()
  val values = mutableMapOf("pause" to "yes", "speed" to "1.0")
  private var from = 0.0
  private var since = 0.0
  private var asked = 0
  var filter = """{"state":"working","level":"720/3"}"""
  private fun position() = from + if (values["pause"] == "no") (now - since) / 1000 * values["speed"]!!.toDouble() else 0.0

  private fun move(to: Double) {
    from = to
    since = now
    values.remove("time-pos")
    val turn = ++asked
    later(opens.toLong()) {
      if (turn != asked) return@later
      from = to
      since = now
      values["time-pos"] = "there"
      values["file-format"] = "mp4"
      film.happened("playback-restart")
    }
  }

  /** It stood still that long, in seconds. */
  fun falls(by: Double) {
    from -= by
  }

  override fun command(vararg words: String): Boolean {
    commands += words.joinToString(" ")
    when (words[0]) {
      "loadfile" -> values.remove("file-format").also { move(words[4].substringAfter("start=").toDouble()) }
      "seek" -> move(words[1].toDouble())
      "stop" -> ++asked
    }
    return true
  }

  override fun set(name: String, value: String) {
    if (name == "pause" || name == "speed") {
      from = position()
      since = now
    }
    values[name] = value
  }

  override fun get(name: String): String? = when {
    name.startsWith("vf-metadata") -> filter
    name == "time-pos" && values["time-pos"] != null -> "${position()}"
    name == "time-pos" -> null
    else -> values[name]
  }

  val stream = ByteArrayOutputStream()

  val said = mutableListOf<FilmSaid>()
  val states get() = said.map { it.state }.filter { it != "measured" }
  var made = 0
  val film = FilmPlayer(this, { ++made; this }, { write -> pipe(write) }, 1272 to 2772, said::add)

  private fun pipe(write: (OutputStream) -> Unit): String {
    kotlin.concurrent.thread { write(stream) }
    return "fdclose://7"
  }

  init {
    film.change(first)
    film.canDraw(true)
  }

  // The page
  var clock = PageClock(10.0, now, 1.0, true)

  fun open(n: Int = 1, address: String? = "https://a.com/film.mp4", runs: Boolean = true, width: Int = 1920, height: Int = 1080) {
    clock = PageClock(10.0, now, 1.0, runs)
    film.open(Film(n, address, width, height, clock, PLACE, Film.Headers("Browser", "https://a.com/", "")))
  }

  fun tell(time: Double = clock.now(now), rate: Double = clock.rate, runs: Boolean = clock.runs, n: Int = 1) {
    clock = PageClock(time, now, rate, runs)
    film.clock(n, clock)
  }

  /** As a page does that plays: it says every 250 ms where it is. */
  fun plays(seconds: Double) = repeat((seconds * 4).toInt()) {
    pass(250.0)
    tell()
  }

  /** How far the picture is from the page. */
  val off get() = position() - clock.now(now)

  companion object {
    val PLACE = FilmPlace(0.0, 100.0, 1080.0, 608.0, "contain")
    val SETTINGS = FilmSettings("/m.gguf", "/kernels", "/trusted.pem", 700, listOf(540 to "max-360/3", 1080 to "max-720/3", 2160 to "max-1080/3"))
  }
}

class FilmPlayerTest {
  @Test fun `it opens ahead, waits for the page and is shown in step with it`() {
    val b = Bench()
    b.open()
    assertTrue(b.commands.any { it == "loadfile https://a.com/film.mp4 replace -1 start=10.500" })
    assertEquals(emptyList<String>(), b.states)
    b.plays(2.0)
    assertEquals(listOf("shows"), b.states)
    assertEquals(0.0, b.off, 0.02)
  }

  @Test fun `one that is slow begins further ahead, and one that is too slow leaves it to the page`() {
    val slow = Bench(opens = 1500.0)
    slow.open()
    slow.plays(12.0)
    assertEquals("shows", slow.states.last())
    val far = Bench(opens = 6000.0)
    far.open()
    far.plays(30.0)
    assertEquals(listOf("failed", "over"), far.states)
  }

  @Test fun `a site that does not answer, or whose connection breaks, is asked once more`() {
    val silent = Bench(opens = 1e6)
    silent.open()
    silent.plays(2.0)
    silent.opens = 200.0
    silent.plays(2.0)
    val broken = Bench(opens = 1e6)
    broken.open()
    broken.plays(0.5)
    broken.opens = 200.0
    broken.film.happened("unplayable loading failed")
    broken.plays(1.0)
    for (b in listOf(silent, broken)) {
      assertEquals(listOf("shows"), b.states)
      assertEquals(2, b.commands.count { it.startsWith("loadfile") })
      assertEquals(0.0, b.off, 0.02)
    }
  }

  @Test fun `a video that is never there leaves it to the page`() {
    val b = Bench(opens = 1e6)
    b.open()
    b.plays(4.5)
    assertEquals(emptyList<String>(), b.states)
    b.plays(1.0)
    assertEquals(listOf("failed", "over"), b.states)
    assertNull(b.film.film)
  }

  @Test fun `a player that falls behind catches up once, and then leaves it to the page`() {
    val b = Bench()
    b.open()
    b.plays(2.0)
    b.falls(1.0)
    b.plays(2.0)
    assertEquals(listOf("shows", "hidden", "shows"), b.states)
    b.falls(1.0)
    b.plays(1.0)
    assertEquals(listOf("failed", "over"), b.states.takeLast(2))
  }

  @Test fun `another quality of the page is another level`() {
    val b = Bench()
    b.open(width = 640, height = 360)
    b.film.sized(1, 640, 360)
    assertFalse(b.commands.any { "level" in it })
    b.film.sized(1, 1920, 1080)
    assertEquals("vf-command @rife level max-720/3", b.commands.last())
  }

  @Test fun `a pause stands, and goes on without a jump`() {
    val b = Bench()
    b.open()
    b.plays(2.0)
    val jumps = b.commands.count { it.startsWith("seek") }
    b.tell(runs = false)
    b.pass(60_000.0)
    assertEquals("yes", b.values["pause"])
    assertEquals(0.0, b.off, 0.02)
    b.tell(runs = true)
    b.plays(2.0)
    assertEquals(0.0, b.off, 0.02)
    assertEquals(jumps, b.commands.count { it.startsWith("seek") })
    assertFalse("hidden" in b.states)
  }

  @Test fun `a video that stands is shown where it stands, also after a jump`() {
    val b = Bench()
    b.open(runs = false)
    b.pass(500.0)
    assertEquals(listOf("shows"), b.states)
    b.tell(time = 100.0)
    assertEquals("hidden", b.states.last())
    b.pass(500.0)
    assertEquals("shows", b.states.last())
    assertEquals(0.0, b.off, 1e-9)
  }

  @Test fun `a jump shows the page's own picture until ours is there`() {
    val b = Bench()
    b.open()
    b.plays(2.0)
    b.tell(time = 300.0)
    assertEquals("hidden", b.states.last())
    b.plays(2.0)
    assertEquals(listOf("shows", "hidden", "shows"), b.states)
    assertEquals(0.0, b.off, 0.02)
  }

  @Test fun `another speed goes to the player and to the filter`() {
    val b = Bench()
    b.open()
    b.plays(2.0)
    b.tell(rate = 2.0)
    assertEquals("2.0", b.values["speed"])
    assertTrue("vf-command @rife speed 2.0" in b.commands)
    b.plays(3.0)
    assertEquals(0.0, b.off, 0.04)
    assertFalse("hidden" in b.states)
  }

  @Test fun `at its end the last picture stands, and the beginning follows`() {
    val b = Bench()
    b.open()
    b.plays(2.0)
    b.tell(runs = false)
    b.pass(3000.0)
    assertEquals("shows", b.states.last())
    b.tell(time = 0.0, runs = true)
    b.plays(2.0)
    assertEquals(listOf("shows", "hidden", "shows"), b.states)
    assertEquals(0.0, b.off, 0.02)
  }

  @Test fun `the next video takes the place of the one before, in the same player`() {
    val b = Bench()
    b.open()
    b.plays(2.0)
    b.film.close(1)
    assertEquals("over", b.states.last())
    b.open(n = 2, address = "https://a.com/next.mp4")
    b.tell(time = 500.0, n = 1) // of the one before, too late
    b.pass(700.0)
    assertEquals(2, b.said.last { it.state == "shows" }.n)
    assertEquals(1, b.made)
  }

  @Test fun `without a place to draw it waits, and after a rest there is another player`() {
    val b = Bench()
    b.film.canDraw(false)
    b.open()
    assertFalse(b.commands.any { it.startsWith("loadfile") })
    b.film.canDraw(true)
    b.plays(2.0)
    assertEquals("shows", b.states.last())
    assertEquals(b, b.film.rest())
    assertEquals("over", b.states.last())
    b.commands.clear()
    b.open(n = 2)
    assertEquals(2, b.made)
    assertTrue("the filter is made anew", b.values["vf"]!!.contains("level=max-720/3"))
  }

  @Test fun `what mpv or the network says ends it`() {
    val unplayable = Bench()
    unplayable.open()
    unplayable.film.happened("log error ffmpeg: https: 403")
    repeat(2) { unplayable.film.happened("unplayable loading failed") }
    assertEquals("unplayable loading failed log error ffmpeg: https: 403", unplayable.said.first { it.state == "failed" }.why)
    for ((filter, why) in listOf("""{"state":"failed","error":"no memory"}""" to "no memory", """{"state":"enough"}""" to "enough")) {
      val b = Bench()
      b.filter = filter
      b.open()
      b.plays(2.0)
      assertEquals(why, b.said.first { it.state == "failed" }.why)
      assertEquals("over", b.states.last())
    }
  }

  @Test fun `only https is opened, and nothing without settings`() {
    val file = Bench()
    file.open(address = "file:///data/data/x")
    assertEquals("failed", file.states.single())
    val off = Bench(first = null)
    off.open()
    assertEquals("failed", off.states.single())
    assertEquals(0, file.made + off.made)
  }

  @Test fun `the level follows the size of the video and the settings`() {
    val b = Bench()
    b.open(width = 640, height = 360)
    assertTrue(b.values["vf"]!!.contains("level=max-360/3"))
    assertTrue(b.values["vf"]!!.contains("max-width=2772:max-height=1272"))
    b.film.change(Bench.SETTINGS.copy(levels = listOf(0 to "720/4")))
    assertEquals("vf-command @rife level 720/4", b.commands.last())
    b.film.close(1)
    b.open(n = 2, width = 1080, height = 1920)
    assertTrue(b.values["vf"]!!.contains("max-width=1272:max-height=2772"))
    assertEquals("max-720/3", Bench.SETTINGS.levelFor(1080, 1920, 1272 to 2772))
    assertEquals("max-1080/3", Bench.SETTINGS.levelFor(3840, 2160, 1272 to 2772))
    assertEquals("max-1080/3", Bench.SETTINGS.levelFor(7680, 4320, 5000 to 9000))
    b.film.change(null)
    assertEquals(listOf("failed", "over"), b.states.takeLast(2))
  }

  private fun FilmPlayer.part(start: Double, end: Double, offset: Double = 0.0, webm: Boolean = false) = piece(1, FilmParts.Part(start, end, true, offset, webm, byteArrayOf(start.toInt().toByte())))

  @Test fun `a stream begins with its piece and by the time of the page`() {
    val b = Bench()
    b.open(address = null)
    b.film.begins(1, byteArrayOf(9))
    b.film.part(4.0, 6.0, offset = 10.0)
    assertFalse(b.commands.any { it.startsWith("loadfile") })
    b.film.part(10.0, 14.0, offset = 10.0, webm = true)
    assertTrue(b.commands.any { it == "loadfile fdclose://7 replace -1 start=0.500" })
    assertEquals("", b.values["demuxer-lavf-format"])
    b.plays(2.0)
    assertEquals(listOf("shows"), b.states)
    assertEquals(0.0, b.off + 10.0, 0.02)
    assertEquals(10.0, b.film.film!!.offset, 0.0)
  }

  @Test fun `a live page has little ahead, and its times are those of the day`() {
    val b = Bench()
    val day = 1.8e9
    b.open(address = null)
    b.film.begins(1, byteArrayOf(9))
    b.film.part(9.0, 10.2, offset = -day)
    assertTrue(b.commands.any { it == "loadfile fdclose://7 replace -1 start=1800000010.500" })
  }

  @Test fun `a stream whose pieces do not come leaves it to the page`() {
    val b = Bench()
    b.open(address = null)
    b.plays(6.0)
    assertEquals(listOf("failed", "over"), b.states)
  }

  @Test fun `the site hears what the browser would tell it`() {
    val page = "https://a.com/watch?v={1|2}#part"
    assertEquals("https://a.com/watch?v={1|2}", FilmPlayer.referrer("", page, "https://a.com/film.mp4"))
    assertEquals("https://a.com/", FilmPlayer.referrer("", page, "https://b.com/film.mp4"))
    assertEquals("https://a.com/", FilmPlayer.referrer("", page, "https://a.com.evil.org/film.mp4"))
    assertEquals("", FilmPlayer.referrer("no-referrer", page, "https://a.com/film.mp4"))
    assertEquals("a=1; path=/; domain=v.a.com\nb=x=y; path=/; domain=v.a.com", FilmPlayer.cookiesFor("https://v.a.com:8443/film.mp4", "a=1; b=x=y"))
    assertEquals("", FilmPlayer.cookiesFor("https://a.com/", null))
  }
}

class FilmPartsTest {
  private fun part(start: Double, end: Double, name: Int, key: Boolean = false) = FilmParts.Part(start, end, key, 0.0, false, byteArrayOf(name.toByte()))

  private fun FilmParts.all(time: Double): List<Int> {
    val out = ByteArrayOutputStream()
    write(from(time)!!, out) { close() }
    return out.toByteArray().map { it.toInt() }
  }

  @Test fun `pictures that come one by one follow each other`() {
    val parts = FilmParts()
    parts.begin(byteArrayOf(9))
    for (n in 0 until 240) parts.add(part(n / 120.0, (n + 1) / 120.0 + if (n % 3 == 0) 0.001 else -0.001, n % 100, key = n % 120 == 0))
    parts.begin(byteArrayOf(9)) // the same again changes nothing
    parts.add(part(2.0, 2.1, 77))
    parts.begin(byteArrayOf(8))
    parts.add(part(2.1, 2.2, 78, key = true)) // another kind: the end of this stream
    assertEquals(listOf(9) + (120 until 240).map { it % 100 } + 77, parts.all(1.5))
    assertEquals(listOf(9), parts.all(0.5).take(1))
  }

  @Test fun `a piece that says it ends a picture later than the next one begins stays`() {
    val parts = FilmParts()
    parts.begin(byteArrayOf(9))
    parts.add(part(0.0, 0.2, 1, key = true))
    parts.add(part(0.167, 0.6, 2))
    parts.add(part(0.567, 0.7, 3))
    parts.begin(byteArrayOf(8)) // the end of this stream
    parts.add(part(0.7, 0.8, 4, key = true))
    assertEquals(listOf(9, 1, 2, 3), parts.all(0.6))
  }

  @Test fun `another quality takes the place of the one before`() {
    val parts = FilmParts()
    parts.begin(byteArrayOf(9))
    for (n in 0 until 6) parts.add(part(n.toDouble(), n + 1.0, n, key = n % 2 == 0))
    parts.begin(byteArrayOf(8))
    for (n in 2 until 6) parts.add(part(n.toDouble(), n + 1.0, 10 + n, key = n % 2 == 0))
    assertEquals(listOf(9, 0, 1), parts.all(1.5))
    assertEquals(8, FilmParts().run { begin(byteArrayOf(8)); add(part(0.0, 1.0, 1, key = true)); from(0.5)!!.init[0].toInt() })
  }
}
