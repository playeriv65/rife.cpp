// A film with more pictures a second, without its sound: swift run frames <model.gguf> <in.mp4> <out.mp4> <fps>
import AVFoundation
import Rife

@main struct Film {
  static func main() async throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 5, let fps = Double(arguments[4]) else { fatalError("frames <model.gguf> <in.mp4> <out.mp4> <fps>") }
    let interpolator = try Interpolator(model: URL(filePath: arguments[1]))

    let asset = AVURLAsset(url: URL(filePath: arguments[2]))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { fatalError("no film in \(arguments[2])") }
    let reader = try AVAssetReader(asset: asset)
    let format = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
    nonisolated(unsafe) let output = AVAssetReaderTrackOutput(track: track, outputSettings: format)  // only the stream below reads it
    reader.add(output)
    reader.startReading()
    let film = AsyncStream { output.copyNextSampleBuffer().flatMap { TimedPicture($0) } }

    let size = try await track.load(.naturalSize)
    let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.transform = try await track.load(.preferredTransform)
    let pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
    let writer = try AVAssetWriter(outputURL: URL(filePath: arguments[3]), fileType: .mp4)
    writer.add(input)
    guard writer.startWriting() else { throw writer.error! }

    var count = 0
    for try await frame in interpolator.frames(of: film, fps: fps) {
      if count == 0 { writer.startSession(atSourceTime: frame.time) }
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      guard pictures.append(frame.picture, withPresentationTime: frame.time) else { throw writer.error! }
      count += 1
    }
    if let error = reader.error { throw error }
    input.markAsFinished()
    await writer.finishWriting()
    if let error = writer.error { throw error }
    print("\(count) pictures")
  }
}
