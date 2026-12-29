package com.playeriv65.rife_kit

import java.io.OutputStream
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** What this needs of mpv: options and properties by name. */
interface Mpv {
  /** Whether mpv took it. */
  fun command(vararg words: String): Boolean

  operator fun set(name: String, value: String)

  operator fun get(name: String): String?

  fun number(name: String): Double? = this[name]?.toDoubleOrNull()
}

/** One thread with its clock; everything here happens in it. */
interface Works {
  /** ms since 1970, as pages count too. */
  val now: Double

  fun later(ms: Long, work: () -> Unit)
}

/** Where a video lies in the view of its page, in pixels, and how it fits in there (`object-fit` of CSS). */
data class FilmPlace(val left: Double, val top: Double, val width: Double, val height: Double, val fit: String) {
  /**
   * The pixels for it in a view of the size [room]: left, top, width and height. One more on each side than it touches, as the browser rounds the hole in the page in
   * its own way: beside a film that is smaller than the hole the white ground of the page would show as a line. At the edge of [room] there is nothing to hide.
   */
  fun pixels(room: Pair<Int, Int>): List<Int> {
    fun side(from: Double, size: Double, room: Int): Pair<Int, Int> {
      val (first, end) = floor(from).toInt() to ceil(from + size).toInt()
      return (if (first > 0) first - 1 else first) to (if (end < room) end + 1 else end)
    }
    val (left, right) = side(this.left, width, room.first)
    val (top, bottom) = side(this.top, height, room.second)
    return listOf(left, top, right - left, bottom - top)
  }
}

/** How the player makes new frames, as the settings of RIFE Kit have it. [levels]: by the lines of a video, the smallest first; a larger one takes the last. */
data class FilmSettings(val model: String, val kernels: String, val certificates: String, val megahertz: Int, val levels: List<Pair<Int, String>>) {
  /** [screen]: its shorter and longer side. No frame is made larger than that. */
  fun levelFor(width: Int, height: Int, screen: Pair<Int, Int>): String {
    val scale = minOf(1.0, screen.first.toDouble() / min(width, height), screen.second.toDouble() / max(width, height))
    val lines = (min(width, height) * scale).roundToInt()
    return (levels.firstOrNull { it.first >= lines } ?: levels.last()).second
  }
}

/** One video of the page. [address]: null for one that the page puts together itself, whose pieces follow. [headers]: what the browser would say to the site. */
class Film(val n: Int, val address: String?, var width: Int, var height: Int, var clock: PageClock, var place: FilmPlace, val headers: Headers) {
  class Headers(val agent: String, val referrer: String, val cookies: String)

  val parts = if (address == null) FilmParts() else null
  var shows = false
  var ready = false // the player stands or runs where it should
  var lead = LEAD
  var offset = 0.0 // s that the page puts a stream later than its pieces say
  var opened = false
  var waits = 0.0 // since when for a picture, in ms
  var again = false // the site was asked a second time
  var fell = Double.NEGATIVE_INFINITY // when the player was last too far from the page by itself, in ms

  companion object {
    const val LEAD = 0.5 // s of the video
  }
}

/** What the page is told (web/webview/native/film.js). */
data class FilmSaid(val n: Int, val state: String, val place: FilmPlace? = null, val why: String? = null, val filter: String? = null)

/**
 * mpv in step with the <video> of a page, which has the sound and the time. Whenever the two are not at the same place the page is told to show its own picture, and when it does not work at all, that it does not.
 *
 * [make]: a new mpv; [pipe]: an address for mpv from which it reads what the function writes, in a thread of its own; [screen]: its shorter and longer side.
 */
class FilmPlayer(
  private val works: Works,
  private val make: (FilmSettings) -> Mpv,
  private val pipe: ((OutputStream) -> Unit) -> String,
  private val screen: Pair<Int, Int>,
  private val say: (FilmSaid) -> Unit,
) {
  var player: Mpv? = null
    private set
  var film: Film? = null
    private set
  private var settings: FilmSettings? = null
  private var upright: Boolean? = null // the filter was made for a picture that is higher than wide
  private var draws = false
  private val follower = Follower()
  private var speed = 0.0
  private var complaint = ""
  private var turn = 0 // of `tick`: only the last one counts

  fun change(next: FilmSettings?) {
    // Everything but the level is given to mpv only once
    if (next?.copy(levels = emptyList()) != settings?.copy(levels = emptyList())) upright = null
    settings = next
    film?.let { if (next == null) fail(it, "off") else tune(it) }
  }

  /** Whether there is something to draw on. The decoder's pictures go to the screen as they are, so it wants to know where: a video waits for it. */
  fun canDraw(on: Boolean) {
    draws = on
    film?.takeIf { on && !it.opened }?.let(::load)
  }

  fun open(next: Film) {
    film?.parts?.close()
    val settings = settings ?: return say(FilmSaid(next.n, "failed", why = "off"))
    if (next.address?.startsWith("https://") == false) return say(FilmSaid(next.n, "failed", why = "address")) // mpv would open any file
    val player = player ?: make(settings).also { player = it }
    film = next
    next.waits = works.now
    complaint = ""
    tune(next)
    fit(next.place)
    pace(next.clock.rate)
    val tick = ++turn
    works.later(OFTEN) { tick(tick, 0) }
    if (next.address == null) return
    player["user-agent"] = next.headers.agent
    player["referrer"] = next.headers.referrer
    // FFmpeg sends them to the site of the video and to no other that this leads to
    player["stream-lavf-o"] = ""
    if (next.headers.cookies.isNotEmpty()) player.command("change-list", "stream-lavf-o", "append", "cookies=${next.headers.cookies}")
    load(next)
  }

  fun clock(n: Int, next: PageClock) {
    val film = of(n) ?: return
    val player = player!!
    val before = film.clock
    film.clock = next
    if (before.rate != next.rate) {
      pace(next.rate)
      follower.reset()
    }
    if (!film.opened) return load(film)
    if (!before.runs) film.waits = works.now
    if (before.jumps(next)) {
      film.waits = works.now
      return jump(film)
    }
    if (film.ready && before.runs != next.runs) {
      player["pause"] = if (next.runs) "no" else "yes"
      follower.reset()
      if (next.runs) shown(film)
    }
  }

  /** The page goes on in another quality. */
  fun sized(n: Int, width: Int, height: Int) {
    val film = of(n)?.takeIf { it.width != width || it.height != height } ?: return
    film.width = width
    film.height = height
    tune(film)
  }

  fun moved(n: Int, place: FilmPlace) {
    val film = of(n) ?: return
    film.place = place
    fit(place)
    if (film.shows) say(FilmSaid(n, "shows", place))
  }

  fun begins(n: Int, init: ByteArray) {
    of(n)?.parts?.begin(init)
  }

  fun piece(n: Int, part: FilmParts.Part) {
    val film = of(n) ?: return
    film.parts!!.add(part)
    if (!film.opened) load(film)
  }

  fun close(n: Int) {
    of(n)?.let(::end)
  }

  /** Another page. */
  fun leave() {
    film?.let(::end)
  }

  /** Lets go of everything; the next video starts anew. Returns the player, which the caller ends. */
  fun rest(): Mpv? {
    leave()
    upright = null
    return player.also { player = null }
  }

  fun happened(event: String) {
    if (event.startsWith("log ")) complaint = event
    val film = film ?: return
    when {
      event == "playback-restart" -> restarted(film)
      event.startsWith("unplayable ") -> if (!askAgain(film)) fail(film, "$event $complaint")
    }
  }

  private fun of(n: Int) = film?.takeIf { it.n == n }

  private fun now(film: Film) = film.clock.now(works.now)

  /** Where to begin so that the page comes by when the first picture is there. */
  private fun ahead(film: Film) = now(film) + if (film.clock.runs) film.lead * film.clock.rate else 0.0

  /** Where the player is, by the page's time. */
  private fun at(film: Film) = player!!.number("time-pos")?.plus(film.offset)

  private fun pace(rate: Double) {
    player!!["speed"] = "$rate"
    player!!.command("vf-command", FILTER, "speed", "$rate")
    speed = rate
  }

  private fun fit(place: FilmPlace) {
    player!!["keepaspect"] = if (place.fit == "fill") "no" else "yes"
    player!!["panscan"] = if (place.fit == "cover") "1" else "0"
  }

  /** The filter for this video, or its level. */
  private fun tune(film: Film) {
    val settings = settings!!
    val level = settings.levelFor(film.width, film.height, screen)
    val stands = film.height > film.width
    if (upright == stands) {
      player!!.command("vf-command", FILTER, "level", level)
      return
    }
    upright = stands
    val (width, height) = if (stands) screen else screen.second to screen.first
    // Commas and colons in a path would end it: these are ours and have none
    val options = "library=librife.so:model=${settings.model}:cache=${settings.kernels}:level=$level:display=$RATE:max-width=$width:max-height=$height:share=0.95:gpu-mhz=${settings.megahertz}"
    player!!["vf"] = "$FILTER:rife=$options"
  }

  private fun waits(film: Film) {
    if (film.shows) film.waits = works.now
    hide(film)
    film.ready = false
    follower.reset()
    player!!["pause"] = "yes"
  }

  private fun load(film: Film) {
    if (!draws) return // then this comes again
    val target = ahead(film)
    if (film.address != null) {
      waits(film)
      film.opened = true
      player!!["demuxer-lavf-format"] = ""
      player!!.command("loadfile", film.address, "replace", "-1", "start=${seconds(target)}")
      return
    }
    val parts = film.parts!!
    // A live page may have less than that ahead: the player waits for the rest
    val first = parts.from(target) ?: parts.from(now(film))
    film.opened = first != null
    if (first != null || film.ready) waits(film)
    if (first == null) return // the next piece asks again
    film.offset = first.offset
    player!!["demuxer-lavf-format"] = if (first.webm) "" else "mov" // mpv has a reader of its own for WebM
    val address = pipe { to ->
      parts.write(first, to) { end ->
        works.later(0) { if (this.film === film) works.later(max(0, ((end - now(film)) * 1000).toLong())) { if (this.film === film) load(film) } }
      }
    }
    player!!.command("loadfile", address, "replace", "-1", "start=${seconds(max(0.0, target - film.offset))}")
  }

  /** A connection may break, or never answer, and the next one works. */
  private fun askAgain(film: Film): Boolean {
    if (film.address == null || film.again || film.shows) return false
    film.again = true
    load(film)
    return true
  }

  private fun jump(film: Film) {
    if (film.parts != null) return load(film) // a pipe has no way back
    waits(film)
    player!!.command("seek", seconds(ahead(film)), "absolute+exact")
  }

  /** The picture of the place that it was sent to is there. */
  private fun restarted(film: Film) {
    val player = player!!
    if (film.ready) return
    val at = at(film) ?: return
    val ahead = at - now(film)
    if (!film.clock.runs) {
      if (abs(ahead) > NEAR) return jump(film)
      film.ready = true
      return shown(film)
    }
    if (ahead < 0) {
      film.lead = (film.lead - ahead / film.clock.rate) * 1.25
      if (film.lead > MOST_LEAD) return fail(film, "too slow")
      return jump(film)
    }
    film.ready = true
    works.later((ahead / film.clock.rate * 1000).toLong()) {
      if (this.film === film && film.ready && film.clock.runs) {
        player["pause"] = "no"
        works.later(OFTEN / 2) { if (this.film === film && film.ready) shown(film) }
      }
    }
  }

  private fun tick(turn: Int, count: Int) {
    val film = film ?: return
    val player = player!!
    if (turn != this.turn) return
    works.later(OFTEN) { tick(turn, count + 1) }
    if (count % 10 == 9) look(film, player)
    if (this.film !== film || !film.clock.runs) return
    if (!film.ready) {
      val waited = works.now - film.waits
      if (waited > PATIENCE) fail(film, "no picture $complaint")
      else if (waited > PATIENCE / 2 && player["file-format"] == null) askAgain(film)
      return
    }
    if (player["pause"] != "no") return
    val at = at(film) ?: return
    val factor = follower.speed(at, now(film))
    if (factor == null) {
      if (works.now - film.fell < FALLS) return fail(film, "falls behind")
      film.fell = works.now
      return jump(film)
    }
    val wanted = film.clock.rate * factor
    if (wanted != speed) player["speed"] = "$wanted"
    speed = wanted
  }

  /** Once a second: whether there are new frames, and what they take. */
  private fun look(film: Film, player: Mpv) {
    val said = player["vf-metadata/${FILTER.drop(1)}"] ?: return
    fun value(name: String) = Regex("\"$name\":\"([^\"]*)\"").find(said)?.groupValues?.get(1)
    when (value("state")) {
      "failed" -> fail(film, value("error").orEmpty())
      "enough" -> fail(film, "enough")
      else -> say(FilmSaid(film.n, "measured", filter = said))
    }
  }

  private fun shown(film: Film) {
    film.shows = true
    say(FilmSaid(film.n, "shows", film.place))
  }

  private fun hide(film: Film) {
    if (film.shows) say(FilmSaid(film.n, "hidden"))
    film.shows = false
  }

  private fun fail(film: Film, why: String) {
    say(FilmSaid(film.n, "failed", why = why))
    end(film)
  }

  private fun end(film: Film) {
    film.parts?.close()
    this.film = null
    ++turn
    player?.command("stop")
    say(FilmSaid(film.n, "over"))
  }

  companion object {
    private const val FILTER = "@rife"
    const val RATE = 60 // Hz, what the surface asks the screen for
    private const val MOST_LEAD = 4.0
    private const val NEAR = 0.06
    private const val OFTEN = 100L // ms
    private const val PATIENCE = 5000.0 // ms without a picture while the page plays, which shows its own meanwhile
    private const val FALLS = 5000.0 // ms in which this may happen once

    private val SITE = Regex("^https?://[^/?#]+")

    /** For mpv, which takes a minus as "from the end". */
    private fun seconds(time: Double) = "%.3f".format(Locale.ROOT, time)

    /** What a browser says of the page to another address, by the page's rule. */
    fun referrer(rule: String, page: String, to: String): String {
      val site = SITE.find(page)?.value ?: return ""
      val whole = page.substringBefore('#')
      val same = SITE.find(to)?.value == site
      return when (rule) {
        "no-referrer" -> ""
        "origin", "strict-origin" -> "$site/"
        "same-origin" -> if (same) whole else ""
        "unsafe-url", "no-referrer-when-downgrade" -> whole
        else -> if (same) whole else "$site/"
      }
    }

    /** Cookies as the browser would send them (`a=b; c=d`), in the form in which FFmpeg takes them: one a line, with the site. */
    fun cookiesFor(address: String, sent: String?): String {
      val host = SITE.find(address)?.value?.substringAfter("://")?.substringAfterLast('@')?.substringBefore(':') ?: return ""
      return sent.orEmpty().split("; ").filter { it.isNotEmpty() }.joinToString("\n") { "$it; path=/; domain=$host" }
    }
  }
}
