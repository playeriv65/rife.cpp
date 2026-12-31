# rife.cpp for Swift

New pictures between the pictures of a video, computed by the network RIFE on the GPU: [the engine for Metal](../docs/metal.md) as a Swift package, for macOS 13 and iOS 16 or later, and from the release after 0.2.3 for Mac Catalyst 16, tvOS 16 and visionOS 1. It builds in the language mode of Swift 6, with its checks of concurrency.

A film with 60 pictures a second:

```swift
import AVFoundation
import Rife

let model = Bundle.main.url(forResource: Rife.model.lastPathComponent, withExtension: nil)!
let interpolator = try Interpolator(model: model, level: .balanced)  // or .smooth, .quality; Rife.devices lists the GPUs

let asset = AVURLAsset(url: url)
let reader = try AVAssetReader(asset: asset)
let format = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
nonisolated(unsafe) let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0], outputSettings: format)
reader.add(output)
reader.startReading()
let film = AsyncStream { output.copyNextSampleBuffer().flatMap { TimedPicture($0) } }

for try await frame in interpolator.frames(of: film, fps: 60) {
  show(frame.picture, at: frame.time)  // CVPixelBuffer, CMTime
}
```

`frames` takes any `AsyncSequence` of `TimedPicture(pixelBuffer, at: time)`: a film, an animation, a burst; the times need not be even. Pictures of the film whose time fits come back as they are. Across a cut, which the engine
finds, and where a picture is repeated, the one before stays. Each picture is prepared once, while the GPU computes those before it; at most four new ones wait for you, so a film of any length needs the same memory. Leave the loop
or cancel its task, and the rest is given up. A whole program, film in and film out: [Example](Example).

The model, 11 MB, is not in the package. `Rife.model` is its address and `Rife.modelSHA256` its checksum, both from the [list of models](../models/models.json): add the file to your app, or let the app download it.

Under it is the call for two pictures, `CVPixelBuffer` or `CGImage`. A picture that is used more than once is prepared:

```swift
let middle = try await interpolator.interpolate(first, second, at: 0.5)

let now = try await interpolator.prepare(pixelBuffer)  // the buffer is free again
let a = try await interpolator.interpolate(before, now, at: 1 / 3)
let b = try await interpolator.interpolate(before, now, at: 2 / 3)
```

- The first picture waits until the network is loaded and its kernels are compiled; so does the first one of another size or format.
- The work is on threads of its own, so the main actor stays free, and any number of tasks may use one `Interpolator`. Its memory is given back when it and its frames are gone.
- Pixel buffers are `32BGRA`, or `420v` and `420f` as cameras and decoders give them, with 8 bits. Each is copied into the memory of the network and the new one out of it; of `420v` and `420f` the processor also
  takes the two halves of the chroma apart. The attachments of the first one, such as its colours, go to the new one.
- A `CGImage` is drawn with 8 bits in the colour space of the first one; what is transparent becomes black.
- Errors are a `RifeError` with a code and the sentence of the engine.

## Which devices

| | computes |
|---|---|
| Mac with an Apple processor; iPhone and iPad from A14 on | the GPU |
| Mac with Intel and AVX2 | the processor, slower |

Tested on 2026-12-31 against PyTorch, in all three formats, on a virtual Mac of GitHub (M1, macOS 26): on its GPU, as a Mac Catalyst app, in the simulators of iOS, tvOS and visionOS, and the way for Intel on the processor, translated by Rosetta.

The package has a [privacy manifest](Sources/Rife/PrivacyInfo.xcprivacy): it collects and tracks nothing; the engine asks for the size of its files (the category of file timestamps).

## Adding it

From version 0.2.2 on, in `Package.swift` or in Xcode under File > Add Package Dependencies:

```swift
.package(url: "https://github.com/playeriv65/rife.cpp", from: "0.2.2")  // product "Rife" of package "rife.cpp"
```

With an engine of your own, built on a Mac with Xcode, cmake and ninja, add this folder's repository as a local package:

```
swift/build.sh build-swift
export RIFE_XCFRAMEWORK=build-swift/CRife.xcframework  # Xcode has to be started from this shell: xed .
```

The example: `cd swift/Example && swift run frames model.gguf in.mp4 out.mp4 60`

## Releasing

SwiftPM takes a version from the tags `v<version>` of this repository and the engine from the address in [Package.swift](../Package.swift), whose checksum has to be in the tagged commit:

1. Run the workflow `swift` and take `CRife.xcframework.zip` from it. It is the same file for as long as the engine does not change.
2. Put it into a release of its own, `swift-<date>`, that is never changed, as those of the models are.
3. Write address and checksum, which the run prints, into `Package.swift`, and commit. The next tag `v<version>` has the package.
