package com.playeriv65.rife_kit

import java.io.IOException
import java.io.OutputStream
import java.util.TreeMap

/** The pieces of a video that a page has given to its own player: a fragmented MP4 or a WebM that can be begun anywhere. */
class FilmParts(private val most: Long = MOST) {
  /** By the page's time, [offset] later than its own. [key]: it needs no other before it. */
  class Part(val start: Double, end: Double, val key: Boolean, val offset: Double, val webm: Boolean, val bytes: ByteArray) {
    var end = end
      internal set
    var init = ByteArray(0) // what belongs in front of it
      internal set

    fun goesWith(other: Part) = init === other.init && offset == other.offset
  }

  private var init = ByteArray(0)
  private val parts = TreeMap<Double, Part>()
  private var size = 0L
  private var closed = false

  @Synchronized fun begin(bytes: ByteArray) {
    if (!init.contentEquals(bytes)) init = bytes
  }

  @Synchronized fun add(part: Part) {
    part.init = init
    // It takes the place of those that begin within it, as another quality does; one that begins before it stays, up to there: a site may say that a piece ends a picture later than it does
    parts.lowerEntry(part.start - EDGE)?.value?.let { it.end = minOf(it.end, part.start) }
    val from = part.start - EDGE
    parts.subMap(from, true, maxOf(from, part.end - EDGE), false).values.toList().forEach(::remove)
    parts.put(part.start, part)?.let { size -= it.bytes.size }
    size += part.bytes.size
    while (size > most && parts.size > 1) remove(if (part.start > parts.firstKey()) parts.firstEntry().value else parts.lastEntry().value)
    (this as Object).notifyAll()
  }

  private fun remove(part: Part) {
    parts.remove(part.start)
    size -= part.bytes.size
  }

  /** The piece to begin with for a [time]. */
  @Synchronized fun from(time: Double): Part? {
    val here = parts.floorEntry(time + EDGE)?.value?.takeIf { it.end > time } ?: return null
    return generateSequence(here) { before(it) }.firstOrNull { it.key }
  }

  private fun before(part: Part) = parts.lowerEntry(part.start)?.value?.takeIf { part.start - it.end < GAP && it.goesWith(part) }

  /** What follows [part], once the page has it; null when it is of another kind, or nothing more comes. */
  @Synchronized private fun after(part: Part): Part? {
    while (!closed) {
      parts.higherEntry(maxOf(part.start, part.end - EDGE))?.value?.takeIf { it.start - part.end < GAP }?.let { return if (it.goesWith(part)) it else null }
      (this as Object).wait()
    }
    return null
  }

  /** Writes the video from [first] on, as it comes, until [to] is closed or something else follows: then [other] is told where that is. */
  fun write(first: Part, to: OutputStream, other: (Double) -> Unit) {
    try {
      to.use {
        it.write(first.init)
        var part = first
        while (true) {
          it.write(part.bytes)
          part = after(part) ?: break
        }
        if (!closed) other(part.end)
      }
    } catch (_: IOException) {
      // the player reads no further
    }
  }

  @Synchronized fun close() {
    closed = true
    (this as Object).notifyAll()
  }

  private companion object {
    const val MOST = 96L shl 20
    const val EDGE = 0.004 // s, less than any picture is seen
    const val GAP = 0.2
  }
}
