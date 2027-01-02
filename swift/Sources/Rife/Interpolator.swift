import CRife
import CoreGraphics
import CoreVideo
import Foundation
import os

/// Computes the pictures between two pictures.
///
/// The network is loaded for the size and format of the first pictures, which takes about a second, and again when they change. Any number of tasks may use one
/// Interpolator. The work is done on threads of its own, so an actor that waits for a picture, such as the main one, stays free. The memory is given back when
/// the Interpolator and its frames are gone.
///
/// Pixel buffers are BGRA (`kCVPixelFormatType_32BGRA`), or 4:2:0 with 8 bits as cameras and decoders give them (`420v` and `420f`); what comes back is like
/// them, attachments included.
public final class Interpolator: Sendable {
  private let model: String
  private let level: Level
  private let device: Int32
  private let npuWait: String
  private let current = OSAllocatedUnfairLock<Network?>(initialState: nil)

  /// - Parameters:
  ///   - model: a file, such as that of `Rife.model`. It is read when the first picture comes
  ///   - device: one of `Rife.devices`; nil: the first one that runs the engine
  public init(model: URL, level: Level = .quality, device: Device? = nil, npuWait: String = "event") throws {
    guard rife_find_level(nil, level.name).level >= 0 else { throw RifeError.last }
    self.model = model.path
    self.level = level
    self.npuWait = npuWait
    self.device = device?.index ?? rife_best_gpu()
  }

  /// Copies a picture into the memory of the network, once for all calls that use it, as a film has them. The buffer is free again when this returns
  public func prepare(_ picture: CVPixelBuffer, isolation: isolated (any Actor)? = #isolation) async throws -> Frame {
    let picture = Passed(picture)
    return try await compute { try self.network(for: Format(picture.value)).prepare(picture.value) }
  }

  /// The picture at `time`: 0 is the first, 1 the second one. `outputs`: how many new pictures there will be between the two, if you know: a single one is
  /// computed for its own time, several share work
  public func interpolate(
    _ first: Frame, _ second: Frame, at time: Float = 0.5, outputs: Int = 0, isolation: isolated (any Actor)? = #isolation
  ) async throws -> CVPixelBuffer {
    try await compute { Passed(try between(first, second, at: time, outputs: outputs)) }.value
  }

  /// The picture at `time`: 0 is the first, 1 the second one
  public func interpolate(
    _ first: CVPixelBuffer, _ second: CVPixelBuffer, at time: Float = 0.5, outputs: Int = 0, isolation: isolated (any Actor)? = #isolation
  ) async throws -> CVPixelBuffer {
    let (first, second) = (Passed(first), Passed(second))
    return try await compute { Passed(try self.once(first.value, second.value, at: time, outputs: outputs)) }.value
  }

  /// The picture at `time`: 0 is the first, 1 the second one. In 8 bits and the colour space of the first one, without transparency
  public func interpolate(
    _ first: CGImage, _ second: CGImage, at time: Float = 0.5, outputs: Int = 0, isolation: isolated (any Actor)? = #isolation
  ) async throws -> CGImage {
    let (first, second) = (Passed(first), Passed(second))
    return try await compute {
      let own = first.value.colorSpace
      let space = own?.model == .rgb && own?.supportsOutput == true ? own! : CGColorSpace(name: CGColorSpace.sRGB)!
      let made = try self.once(try first.value.drawn(in: space), try second.value.drawn(in: space), at: time, outputs: outputs)
      return Passed(try made.withContext(space) { $0.makeImage() })
    }.value
  }

  private func once(_ first: CVPixelBuffer, _ second: CVPixelBuffer, at time: Float, outputs: Int) throws -> CVPixelBuffer {
    let network = try network(for: Format(first))
    guard try Format(second) == network.format else { throw RifeError.different }
    return try between(network.prepare(first), network.prepare(second), at: time, outputs: outputs)
  }

  private func network(for format: Format) throws -> Network {
    try current.withLock { current in
      if let current, current.format == format { return current }
      current = nil  // its memory first
      let network = try Network(model: model, device: device, level: level, npuWait: npuWait, format: format)
      current = network
      return network
    }
  }
}

/// A picture in the memory of the network, for the Interpolator that has prepared it and for as long as it lives. Any number may live at a time; the GPU holds the
/// last three
public final class Frame: @unchecked Sendable {  // nothing changes after init
  let network: Network
  let id: UInt64
  let attachments: CFDictionary?
  private static let last = OSAllocatedUnfairLock<UInt64>(initialState: 0)

  fileprivate init(_ network: Network, _ picture: CVPixelBuffer) {
    self.network = network
    id = Frame.last.withLock { last in
      last += 1
      return last
    }
    attachments = CVBufferCopyAttachments(picture, .shouldPropagate)
  }
  deinit { rife_release(network.handle, id) }
}

/// What a network is loaded for
struct Format: Equatable, Sendable {
  let width: Int
  let height: Int
  let pixels: OSType

  init(_ picture: CVPixelBuffer) throws {
    width = CVPixelBufferGetWidth(picture)
    height = CVPixelBufferGetHeight(picture)
    pixels = CVPixelBufferGetPixelFormatType(picture)
    guard [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange].contains(pixels) else {
      throw RifeError(code: .badArgument, message: "a pixel buffer is 32BGRA, 420v or 420f")
    }
  }
}

final class Network: @unchecked Sendable {  // rife.h: its functions may be called from several threads at once
  let format: Format
  fileprivate let handle: OpaquePointer
  private let level: Int32

  init(model: String, device: Int32, level: Level, npuWait: String, format: Format) throws {
    let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "rife.cpp")  // an app on iOS may not write elsewhere
    let opened = model.withCString { model in
      folder.path.withCString { cache in
        var options = rife_options()
        (options.model, options.gpu, options.cache) = (model, device, cache)
        var video = rife_video()
        (video.width, video.height, video.bits) = (Int32(format.width), Int32(format.height), 8)
        if format.pixels == kCVPixelFormatType_32BGRA {
          (video.rgb, video.order) = (1, Int32(RIFE_BGRA.rawValue))
        } else {
          (video.subsample_x, video.subsample_y) = (1, 1)
        }
        return npuWait.withCString { wait in
          options.npu_wait = wait
          return rife_open_sized(&options, MemoryLayout<rife_options>.size, &video)
        }
      }
    }
    guard let opened else { throw RifeError.last }
    let found = rife_find_level(opened, level.name).level
    guard found >= 0 else {  // more blocks than the model has
      let error = RifeError.last
      rife_close(opened)
      throw error
    }
    handle = opened
    self.level = found
    self.format = format
  }
  deinit { rife_close(handle) }

  func prepare(_ picture: CVPixelBuffer) throws -> Frame {
    let prepared = Frame(self, picture)
    try picture.withPlanes(.readOnly) { plane, stride in
      var frame = rife_frame()
      (frame.id, frame.stride) = (prepared.id, stride)
      frame.plane = (UnsafeRawPointer(plane.0), UnsafeRawPointer(plane.1), UnsafeRawPointer(plane.2))
      frame.full_range = format.pixels == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ? 0 : 1
      frame.chroma_location = picture.chromaLocation
      guard rife_prepare(handle, &frame, level) == RIFE_OK else { throw RifeError.last }
    }
    return prepared
  }

  /// Whether nothing belongs between the two: a cut, or the same picture again
  func still(_ first: Frame, _ second: Frame) throws -> Bool {
    guard first.network === second.network else { return true }
    var (a, b, change) = (rife_frame(), rife_frame(), rife_change())
    (a.id, b.id) = (first.id, second.id)
    guard rife_compare_on_gpu(handle, &a, &b, &change) == RIFE_OK else { throw RifeError.last }
    withExtendedLifetime((first, second)) {}
    return rife_motion_of(change) != RIFE_MOVES
  }

  fileprivate func interpolate(_ first: Frame, _ second: Frame, at time: Float, outputs: Int) throws -> CVPixelBuffer {
    let made = try CVPixelBuffer.blank(format.width, format.height, format.pixels)
    if let attachments = first.attachments { CVBufferSetAttachments(made, attachments, .shouldPropagate) }
    try made.withPlanes([]) { plane, stride in
      var (a, b, out) = (rife_frame(), rife_frame(), rife_output())
      (a.id, b.id, out.plane, out.stride) = (first.id, second.id, plane, stride)
      guard rife_interpolate_one_of(handle, &a, &b, time, level, Int32(outputs), &out) == RIFE_OK else { throw RifeError.last }
    }
    withExtendedLifetime((first, second)) {}  // they are released with their last use
    return made
  }
}

private func between(_ first: Frame, _ second: Frame, at time: Float, outputs: Int) throws -> CVPixelBuffer {
  guard first.network === second.network else { throw RifeError.different }
  return try first.network.interpolate(first, second, at: time, outputs: outputs)
}

extension RifeError {
  fileprivate static let different = RifeError(code: .badArgument, message: "the two pictures differ in size or format, or belong to different interpolators")
}

/// Goes to a thread that computes, while its owner waits and leaves it as it is
private struct Passed<Value>: @unchecked Sendable {
  let value: Value
  init(_ value: Value) { self.value = value }
}

/// Not on the threads of Swift's tasks: the engine blocks until a picture is there
func compute<Value: Sendable>(_ body: @escaping @Sendable () throws -> Value) async throws -> Value {
  try await withCheckedThrowingContinuation { waiting in
    threads.async { waiting.resume(with: Result(catching: body)) }
  }
}
private let threads = DispatchQueue(label: "rife", qos: .userInitiated, attributes: .concurrent)
