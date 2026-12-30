import CRife
import CoreMedia
import CoreVideo

/// A picture of a film, and when it is shown
public struct TimedPicture: @unchecked Sendable {  // whoever gives it away leaves the buffer as it is
  public let picture: CVPixelBuffer
  public let time: CMTime

  public init(_ picture: CVPixelBuffer, at time: CMTime) { (self.picture, self.time) = (picture, time) }

  /// Of a decoder or a camera; nil if there is no picture in it
  public init?(_ sample: CMSampleBuffer) {
    guard let picture = CMSampleBufferGetImageBuffer(sample) else { return nil }
    self.init(picture, at: CMSampleBufferGetPresentationTimeStamp(sample))
  }
}

extension Interpolator {
  /// A film at another rate, from the time of its first picture to that of its last one. Where a new time is that of a picture, it is the picture itself.
  ///
  /// Nothing is made up across a cut, which the engine finds, nor where a picture is repeated or the size changes: there the one before stays. Every picture is
  /// prepared once, while the GPU computes those before it. At most four new pictures wait to be taken, so a film of any length needs the same memory. When the
  /// loop ends or its task is cancelled, what still waits is given up.
  public func frames<Source>(of film: Source, fps: Double) -> Frames<Source> {
    precondition(fps > 0, "fps is \(fps)")
    return Frames(interpolator: self, film: film, fps: fps)
  }
}

public struct Frames<Source: AsyncSequence>: AsyncSequence where Source.Element == TimedPicture {
  let interpolator: Interpolator
  let film: Source
  let fps: Double

  public func makeAsyncIterator() -> Iterator { Iterator(film: film.makeAsyncIterator(), interpolator: interpolator, fps: fps) }

  public struct Iterator: AsyncIteratorProtocol {
    private var film: Source.AsyncIterator
    private let interpolator: Interpolator
    private let fps: Double
    private var start: CMTime?
    private var count = 0  // of the new pictures
    private var first: Shown?
    private var second: (shown: Shown, still: Task<Bool, any Error>)?
    private var span = 0.0  // s, between the last two pictures
    private var ended = false
    private let ahead = Ahead()

    fileprivate init(film: Source.AsyncIterator, interpolator: Interpolator, fps: Double) {
      (self.film, self.interpolator, self.fps) = (film, interpolator, fps)
    }

    public mutating func next() async throws -> TimedPicture? {
      while ahead.tasks.count < 4, !ended {
        try Task.checkCancellation()
        try await step()
      }
      guard !ahead.tasks.isEmpty else { return nil }
      let task = ahead.tasks.removeFirst()
      return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    /// Begins the next new picture, or takes one of the film
    private mutating func step() async throws {
      let (origin, rate) = (start ?? .zero, fps)
      func at(_ n: Int) -> CMTime { origin + CMTime(seconds: Double(n) / rate, preferredTimescale: 240_000) }  // of 24, 25, 30, 60 and 1000/1001 of them exact
      let time = at(count)
      if let a = first, let (b, still) = second {
        let length = (b.source.time - a.source.time).seconds
        let part = length > 0 ? (time - a.source.time).seconds / length : 1
        let what = rife_shown_at(0, length, (time - a.source.time).seconds)
        guard what != RIFE_SECOND else {
          (first, second, span) = (b, nil, length)
          return
        }
        let more = [count - 1, count + 1].contains { rife_shown_at(0, length, (at($0) - a.source.time).seconds) == RIFE_NEW }
        count += 1
        ahead.tasks.append(
          Task { [interpolator] in
            guard what == RIFE_NEW, try await !still.value else { return TimedPicture(a.source.picture, at: time) }
            try Task.checkCancellation()
            return TimedPicture(try await interpolator.interpolate(a.frame, b.frame, at: Float(part), outputs: more ? 2 : 1), at: time)
          })
      } else if let source = try await film.next() {
        let shown = Shown(source: source, frame: try await interpolator.prepare(source.picture))
        if let a = first?.frame {
          second = (shown, Task { try await compute { try a.network.still(a, shown.frame) } })
        } else {
          (first, start) = (shown, source.time)
        }
      } else {
        ended = true
        if let last = first?.source, rife_shown_at(0, span, (time - last.time).seconds) == RIFE_FIRST {
          ahead.tasks.append(Task { TimedPicture(last.picture, at: time) })
        }
      }
    }
  }
}

private struct Shown: Sendable {
  let source: TimedPicture
  let frame: Frame
}

/// The new pictures that are computed already, the next one first. They are given up with the loop that wanted them
private final class Ahead {
  var tasks: [Task<TimedPicture, any Error>] = []
  deinit { for task in tasks { task.cancel() } }
}

extension Frames: Sendable where Source: Sendable {}
