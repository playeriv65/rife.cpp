package com.playeriv65.rife_kit

import kotlin.math.min
import kotlin.properties.Delegates.observable
import kotlin.properties.ReadWriteProperty

/** Whether the window becomes a small one by itself when the user goes to the home screen, and its shape. Android asks nobody at that moment: it has to know before, so [changed] tells it. */
class SmallWindow(private val changed: SmallWindow.() -> Unit) {
  private fun <T> told(first: T): ReadWriteProperty<Any?, T> = observable(first) { _, old, new -> if (old != new) changed() }

  /** What the user wants. */
  var allowed by told(true)
  var filmPlays by told(false)

  /** Width and height of the film of the player. */
  var film by told(0 to 0)

  /** The same of the video of a page that our player shows and that plays, else null. */
  var pageFilm by told<Pair<Int, Int>?>(null)

  val byItself get() = allowed && (filmPlays || pageFilm != null)

  /** Android takes 0.42 to 2.39. */
  val ratio get() = (pageFilm ?: film).let { (width, height) -> if (min(width, height) > 0) width.toDouble() / height else 16.0 / 9 }.coerceIn(0.42, 2.39)
}
