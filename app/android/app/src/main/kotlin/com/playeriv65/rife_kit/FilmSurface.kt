package com.playeriv65.rife_kit

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * How many pixels mpv draws in a view of [width] x [height], which the display then scales to the view without the GPU: a film is drawn with its own pixels, and one that is smaller than 1920 x 1080 as
 * large as it would be there, or subtitles were hard to read. Never more than the view has. The film lies whole in the view, and [filmWidth] x [filmHeight] is how it is seen; 0: not known yet.
 */
fun filmSurface(width: Int, height: Int, filmWidth: Int, filmHeight: Int): Pair<Int, Int> {
  if (min(width, height) <= 0 || min(filmWidth, filmHeight) <= 0) return width to height
  val shown = min(width.toDouble() / filmWidth, height.toDouble() / filmHeight)
  val enough = max(1.0, min(1920.0 / max(filmWidth, filmHeight), 1080.0 / min(filmWidth, filmHeight)))
  val scale = min(1.0, enough / shown)
  return (width * scale).roundToInt() to (height * scale).roundToInt()
}
