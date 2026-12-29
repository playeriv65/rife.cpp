package com.playeriv65.rife_kit

import kotlin.math.abs

/** The time of a page's video as the page last told it. Times of the film in seconds, those of the phone in ms. */
data class PageClock(val time: Double, val at: Double, val rate: Double, val runs: Boolean) {
  fun now(ms: Double) = if (runs) time + (ms - at) / 1000 * rate else time

  /** Whether [next] is not where this one leads to: the page went to another place. */
  fun jumps(next: PageClock) = abs(next.time - now(next.at)) > JUMP

  private companion object {
    const val JUMP = 0.3
  }
}

/** Keeps the player in step with the page: its speed changes a little, never so much that a movement looks wrong. */
class Follower {
  private val last = ArrayDeque<Double>()
  private var corrects = false

  /** How far the player is ahead of the page, in seconds: in the middle of the last measurements, because a single one is as coarse as a frame. */
  var ahead = 0.0
    private set

  fun reset() {
    last.clear()
    corrects = false
    ahead = 0.0
  }

  /** The player is at [player], the page at [page]: how fast it should run, as a factor; null: too far away, it has to jump. */
  fun speed(player: Double, page: Double): Double? {
    last += player - page
    if (last.size > SEEN) last.removeFirst()
    if (last.size < SEEN) return 1.0
    ahead = last.sorted()[SEEN / 2]
    if (abs(ahead) > FAR) return null
    corrects = abs(ahead) > if (corrects) DONE else START
    return if (corrects) 1 - (ahead / WITHIN).coerceIn(-MOST, MOST) else 1.0
  }

  private companion object {
    const val SEEN = 5
    const val FAR = 0.25
    const val START = 0.015
    const val DONE = 0.004
    const val WITHIN = 1.0 // s
    const val MOST = 0.05
  }
}
