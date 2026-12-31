# rife-media3

An effect for [Media3](https://developer.android.com/media/media3/transformer) that gives a film more frames per second:

```kotlin
Rife.open(model, cache).use { rife ->                                  // open until the export has ended
    item.setEffects(Effects(audio, video + RifeEffect(rife, fps = 60f)))
}
```

It goes by the times that it gets. Where `EditedMediaItem.Builder.setSpeed` slows a clip down, the slow part gets new frames too. HDR10 and HLG stay what they are: the network sees the film coded with its curve (`hdrTransfer`), new frames
have 16 bits on the way, and given frames pass untouched. The effect computes on the GPU: for it, `Rife.bestDevice` has to be `Rife.Device.GPU`.

## Another player

`RifeEffect.kt` uses nothing but the public functions of `rife-android`. An adapter for a player of your own does the same:

1. Two `HardwareBuffer`s for the frames before and after, one for the new frame. A decoder's own buffers will do. For OpenGL make them in `RGBA_8888`, and `Rife.textureOf(buffer)` is a texture on the same memory; with more than 8 bits a pixel
   takes two texels, see `Rife.Frame`.
2. Draw a frame into its buffer, coded as the film is (not linear light) and with the first row on top, and wait for the GPU.
3. `rife.follows(before, after)` says whether they belong to one scene. If not, show the one before until the next.
4. `rife.interpolateBlocking(before, after, t, out)` for every time `t` from 0 to 1 that your screen or your file wants. Then the frame after is the one before: give the same `Rife.Frame` object, and it is not read again.

Where frames simply come and go, `rife.frames` does steps 3 and 4.
