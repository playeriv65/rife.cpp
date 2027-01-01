import CoreGraphics
import CoreMedia
import CoreVideo
import CryptoKit
import Foundation
import Metal
import Testing

@testable import Rife

/// Of the pictures that expected.py has made, in the folder RIFE_TEST_DATA with the model
let width = 482
let height = 270
let folder = URL(filePath: ProcessInfo.processInfo.environment["RIFE_TEST_DATA"] ?? "RIFE_TEST_DATA is not set")
let model = folder.appending(path: "model.gguf")

/// The first, the second, and the one between them that PyTorch computes
func pictures(_ format: OSType, _ name: String) throws -> [CVPixelBuffer] {
  let data = try Data(contentsOf: folder.appending(path: "\(name).raw"))
  return try (0..<3).map { n in
    let buffer = try blank(format)
    var from = data.startIndex + n * data.count / 3
    rows(buffer) { row, bytes in
      data.copyBytes(to: UnsafeMutableRawBufferPointer(start: row, count: bytes), from: from..<from + bytes)
      from += bytes
    }
    return buffer
  }
}

func blank(_ format: OSType, width: Int = width) throws -> CVPixelBuffer {
  var buffer: CVPixelBuffer?
  CVPixelBufferCreate(nil, width, height, format, nil, &buffer)
  return try #require(buffer)
}

func rows(_ buffer: CVPixelBuffer, _ body: (UnsafeMutableRawPointer, Int) -> Void) {
  CVPixelBufferLockBaseAddress(buffer, [])
  defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
  let planar = CVPixelBufferIsPlanar(buffer)
  for plane in 0..<max(1, CVPixelBufferGetPlaneCount(buffer)) {
    let start = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, plane)! : CVPixelBufferGetBaseAddress(buffer)!
    let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) : CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<(planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : height) { body(start + y * stride, planar ? width : 4 * width) }
  }
}

func bytes(_ buffer: CVPixelBuffer) -> [UInt8] {
  var all: [UInt8] = []
  rows(buffer) { row, bytes in all += UnsafeRawBufferPointer(start: row, count: bytes) }
  return all
}

func psnr(_ a: [UInt8], _ b: [UInt8]) -> Double {
  let sum = zip(a, b).reduce(0.0) { $0 + pow(Double($1.0) - Double($1.1), 2) }
  return a.count == b.count ? 10 * log10(255 * 255 / max(sum / Double(a.count), 1e-9)) : 0
}

@Test func theModelIsTheOneThatThePackageNames() throws {
  let sum = SHA256.hash(data: try Data(contentsOf: model)).map { String(format: "%02x", $0) }.joined()
  #expect(sum == Rife.modelSHA256)
}

@Test func aDeviceRunsTheEngine() {
  print("version \(Rife.version), devices \(Rife.devices)")
  if let gpu = MTLCreateSystemDefaultDevice() {
    print("Metal devices: \(gpu.name), maxThreadgroupMemoryLength \(gpu.maxThreadgroupMemoryLength), maxThreadsPerThreadgroup \(gpu.maxThreadsPerThreadgroup)")
  }
  #expect(Rife.devices.contains { $0.missing == nil && !$0.name.isEmpty })
}

@Test(arguments: [
  (kCVPixelFormatType_32BGRA, "BGRA"), (kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, "420v"), (kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, "420f"),
])
func thePictureIsThatOfPyTorch(format: OSType, name: String) async throws {
  let p = try pictures(format, name)
  if name == "420f" {
    for b in p { CVBufferSetAttachment(b, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Center, .shouldPropagate) }
  }
  CVBufferSetAttachment(p[0], kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
  for device in Rife.devices where device.missing == nil {  // of a program for Intel also the processor
    let made = try await Interpolator(model: model, level: "full-5", device: device).interpolate(p[0], p[1], at: 0.5)
    let db = psnr(bytes(made), bytes(p[2]))
    print("\(name) on \(device.name): \(db) dB from PyTorch")
    #expect(db > 50)
    #expect(CVPixelBufferGetPixelFormatType(made) == format)
    #expect(CVBufferCopyAttachment(made, kCVImageBufferTransferFunctionKey, nil) != nil)
  }
}

@Test func anImageIsThatOfPyTorch() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA").map { buffer in
    let data = CGDataProvider(data: Data(bytes(buffer)) as CFData)!
    let order = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width, space: CGColorSpace(name: CGColorSpace.displayP3)!,
      bitmapInfo: order, provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
  }
  let made = try await Interpolator(model: model, level: "full-5").interpolate(p[0], p[1])
  #expect(made.colorSpace?.name == CGColorSpace.displayP3)
  let data = try #require(made.dataProvider?.data as Data?)
  let packed = (0..<height).flatMap { y in data[y * made.bytesPerRow..<y * made.bytesPerRow + 4 * width] }
  #expect(psnr(packed, Array(p[2].dataProvider!.data! as Data)) > 50)
}

/// On the main actor, with buffers that it keeps: Swift 6 has to allow that
@MainActor @Test func aFilmTakesEveryPictureOnce() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  let interpolator = try Interpolator(model: model, level: .smooth)
  let whole = bytes(try await interpolator.interpolate(p[0], p[1], at: 0.25))
  let first = try await interpolator.prepare(p[0])
  let second = try await interpolator.prepare(p[1])
  rows(p[0]) { row, bytes in memset(row, 0, bytes) }  // the caller's again
  try await withThrowingTaskGroup(of: [UInt8].self) { group in
    for _ in 0..<4 { group.addTask { bytes(try await interpolator.interpolate(first, second, at: 0.25)) } }
    for try await made in group { #expect(made == whole) }
  }
}

@Test func errorsSayWhatTheEngineSays() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  func error(_ body: () async throws -> Void) async -> RifeError? {
    do { try await body() } catch { return error as? RifeError }
    return nil
  }
  let level = await error { _ = try Interpolator(model: model, level: "best") }
  #expect(level?.code == .badArgument && level!.localizedDescription.contains("smooth, balanced or quality"))
  let file = await error { _ = try await Interpolator(model: URL(filePath: "/no/model.gguf")).interpolate(p[0], p[1]) }
  #expect(file?.code == .badModel && file!.message.contains("/no/model.gguf"))
  let interpolator = try Interpolator(model: model, level: .smooth)
  let size = await error { _ = try await interpolator.interpolate(p[0], try blank(kCVPixelFormatType_32BGRA, width: 64)) }
  #expect(size?.code == .badArgument)
  let frame = try await interpolator.prepare(p[0])
  let stranger = try await Interpolator(model: model, level: .smooth).prepare(p[1])
  let owner = await error { _ = try await interpolator.interpolate(frame, stranger) }
  #expect(owner?.code == .badArgument)
  let format = await error { _ = try await interpolator.interpolate(try blank(kCVPixelFormatType_32ARGB), p[1]) }
  #expect(format?.code == .badArgument)
}

@Test func theMemoryIsGivenBack() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  var frame: Frame? = try await Interpolator(model: model, level: .smooth).prepare(p[0])
  weak let network = frame?.network
  #expect(network != nil)  // the frame still needs it
  frame = nil
  #expect(network == nil)
}

func film(_ pictures: [CVPixelBuffer]) -> AsyncStream<TimedPicture> {  // with 24 a second, from 10 s on
  AsyncStream { next in
    for (n, p) in pictures.enumerated() { next.yield(TimedPicture(p, at: CMTime(value: 240 + CMTimeValue(n), timescale: 24))) }
    next.finish()
  }
}

@MainActor @Test func aFilmGetsTheRateThatIsAskedFor() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  let interpolator = try Interpolator(model: model, level: .smooth)
  var made: [TimedPicture] = []
  for try await frame in interpolator.frames(of: film([p[0], p[1], p[0]]), fps: 60) { made.append(frame) }
  #expect(made.map(\.time) == (0..<6).map { CMTime(value: 600 + $0, timescale: 60) })
  try #require(made.count == 6)
  #expect(made[0].picture === p[0] && made[5].picture === p[0])
  for (n, time) in [(1, Float(0.4)), (2, 0.8)] {
    #expect(psnr(bytes(made[n].picture), bytes(try await interpolator.interpolate(p[0], p[1], at: time))) > 60)
  }
}

@Test func aFilmWithANetworkThatSeesColours() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "colours")
  var made: [TimedPicture] = []
  let interpolator = try Interpolator(model: folder.appending(path: "colours.gguf"), level: "full-5")
  for try await frame in interpolator.frames(of: film([p[0], p[1]]), fps: 48) { made.append(frame) }
  try #require(made.count == 3)
  #expect(psnr(bytes(made[1].picture), bytes(p[2])) > 50)
}

@Test func nothingIsMadeUpAcrossACutOrInAStillPicture() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  let other = try blank(kCVPixelFormatType_32BGRA)
  var y = 0
  rows(other) { row, bytes in
    for x in 0..<bytes { row.storeBytes(of: (x / 128 + y / 32) % 2 == 0 ? 0 : 255, toByteOffset: x, as: UInt8.self) }
    y += 1
  }
  var made: [TimedPicture] = []
  for try await frame in try Interpolator(model: model, level: .smooth).frames(of: film([p[0], other, other, p[1]]), fps: 48) { made.append(frame) }
  try #require(made.count == 7)
  let expected = [p[0], p[0], other, other, other, other, p[1]]
  for (frame, picture) in zip(made, expected) { #expect(frame.picture === picture) }
}

/// Blocks of random brightness that move by 2 pixels a picture; another scene has others
func blocks(_ scene: Int, _ moved: Int) throws -> CVPixelBuffer {
  let buffer = try blank(kCVPixelFormatType_32BGRA)
  var y = 0
  rows(buffer) { row, bytes in
    for x in 0..<bytes / 4 {
      let place = ((x + 180 - 2 * moved) / 90 + y / 90 * 11 + scene * 101) * 7919 % 10007
      let light = UInt32(20 + place * 31 % 216)
      row.storeBytes(of: light * 0x10101 | 0xFF00_0000, toByteOffset: 4 * x, as: UInt32.self)
    }
    y += 1
  }
  return buffer
}

let times = URL(filePath: #filePath).appending(path: "../../../tests/times.tsv").standardized
let films = try! String(contentsOf: times, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map(String.init)

@Test(arguments: films)
func everyPictureHasItsTime(line: String) async throws {
  let field = line.split(separator: "\t").map(String.init)
  var (scene, moved) = (0, 0)
  var film: [TimedPicture] = []
  for (i, time) in field[3].split(separator: " ").enumerated() {
    let mark = i > 0 ? Array(field[4])[i - 1] : "s"
    if mark == "m" { moved += 1 }
    if mark == "c" { scene += 1 }
    film.append(TimedPicture(try blocks(scene, moved), at: CMTime(seconds: Double(time)! / 1e3, preferredTimescale: 1_000_000)))
  }
  let given = film
  let input = AsyncStream { out in
    for picture in given { out.yield(picture) }
    out.finish()
  }
  var made: [String] = []
  for try await frame in try Interpolator(model: model, level: .smooth).frames(of: input, fps: Double(field[2])!) {
    let time = Int(((frame.time - given[0].time).seconds * 1e6).rounded())
    made.append("\(time)=" + (given.firstIndex { $0.picture === frame.picture }.map { "\($0)" } ?? "new"))
  }
  #expect(made == field[5].split(separator: " ").map { $0.hasSuffix("+") ? $0.split(separator: "=")[0] + "=new" : String($0) })
}

/// The film comes from a pool that has no more than eight pictures at a time
@Test func aLongFilmNeedsNoMoreMemory() async throws {
  nonisolated(unsafe) let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  var pool: CVPixelBufferPool?
  let kind = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height] as CFDictionary
  CVPixelBufferPoolCreate(nil, nil, kind, &pool)
  nonisolated(unsafe) let pictures = try #require(pool)
  nonisolated(unsafe) var n = 0
  let film = AsyncStream<TimedPicture> {
    var picture: CVPixelBuffer?
    let most = [kCVPixelBufferPoolAllocationThresholdKey: 8] as CFDictionary
    guard n < 40, CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pictures, most, &picture) == kCVReturnSuccess, let picture else { return nil }
    let source = bytes(p[n % 2])
    var from = 0
    rows(picture) { row, bytes in
      source.withUnsafeBytes { row.copyMemory(from: $0.baseAddress! + from, byteCount: bytes) }
      from += bytes
    }
    n += 1
    return TimedPicture(picture, at: CMTime(value: CMTimeValue(n), timescale: 24))
  }
  var made = 0
  for try await _ in try Interpolator(model: model, level: .smooth).frames(of: film, fps: 48) { made += 1 }
  #expect(n == 40 && made == 79)
}

@Test func aFilmThatIsCancelledGivesTheMemoryBack() async throws {
  let p = try pictures(kCVPixelFormatType_32BGRA, "BGRA")
  struct Weak { weak var network: Network? }
  func cancelled() async throws -> Weak {
    let interpolator = try Interpolator(model: model, level: .smooth)
    let network = Weak(network: try await interpolator.prepare(p[0]).network)
    let frames = interpolator.frames(of: film(Array(repeating: [p[0], p[1]], count: 20).flatMap { $0 }), fps: 60)
    let watching = Task {
      var seen = 0
      for try await _ in frames {
        seen += 1
        if seen == 3 { withUnsafeCurrentTask { $0?.cancel() } }
      }
      return seen
    }
    await #expect(throws: CancellationError.self) { try await watching.value }
    return network
  }
  let left = try await cancelled()
  for _ in 0..<100 where left.network != nil { try await Task.sleep(for: .milliseconds(50)) }  // what the GPU has begun it ends
  #expect(left.network == nil)
}
