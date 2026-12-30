import Accelerate
import CoreGraphics
import CoreVideo

typealias Planes = (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?)
typealias Strides = (Int, Int, Int)

extension CVPixelBuffer {
  static func blank(_ width: Int, _ height: Int, _ format: OSType) throws -> CVPixelBuffer {
    let uses = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true as CFBoolean] as CFDictionary
    var made: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, width, height, format, uses, &made) == kCVReturnSuccess, let made else {
      throw RifeError(code: .failed, message: "no memory for a picture")
    }
    return made
  }

  /// The memory as the engine takes it: BGRA as it lies there, of 4:2:0 the luma. The engine has no kernel for chroma in turns, so U and V are taken apart
  /// before `body`, or put together after it if the buffer is written
  func withPlanes(_ access: CVPixelBufferLockFlags, _ body: (Planes, Strides) throws -> Void) throws {
    guard CVPixelBufferLockBaseAddress(self, access) == kCVReturnSuccess else { throw RifeError(code: .failed, message: "a pixel buffer cannot be locked") }
    defer { CVPixelBufferUnlockBaseAddress(self, access) }
    guard CVPixelBufferIsPlanar(self), let both = CVPixelBufferGetBaseAddressOfPlane(self, 1) else {
      return try body((CVPixelBufferGetBaseAddress(self), nil, nil), (CVPixelBufferGetBytesPerRow(self), 0, 0))
    }
    let (width, height, stride) = (CVPixelBufferGetWidthOfPlane(self, 1), CVPixelBufferGetHeightOfPlane(self, 1), CVPixelBufferGetBytesPerRowOfPlane(self, 1))
    let apart = UnsafeMutableRawPointer.allocate(byteCount: 2 * width * height, alignment: 64)
    defer { apart.deallocate() }
    let half = { vImage_Buffer(data: $0, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width) }
    let (u, v) = (half(apart), half(apart + width * height))
    try withUnsafePointer(to: u) { u in
      try withUnsafePointer(to: v) { v in
        var halves: [UnsafePointer<vImage_Buffer>?] = [u, v]
        let flags = vImage_Flags(kvImageNoFlags)
        if access == .readOnly {
          var channels: [UnsafeRawPointer?] = [UnsafeRawPointer(both), UnsafeRawPointer(both + 1)]
          vImageConvert_ChunkyToPlanar8(&channels, &halves, 2, 2, vImagePixelCount(width), vImagePixelCount(height), stride, flags)
        }
        try body((CVPixelBufferGetBaseAddressOfPlane(self, 0), u.pointee.data, v.pointee.data), (CVPixelBufferGetBytesPerRowOfPlane(self, 0), width, width))
        if access != .readOnly {
          var channels: [UnsafeMutableRawPointer?] = [both, both + 1]
          vImageConvert_PlanarToChunky8(&halves, &channels, 2, 2, vImagePixelCount(width), vImagePixelCount(height), stride, flags)
        }
      }
    }
  }

  /// As rife_frame has it
  var chromaLocation: Int32 {
    let places = [
      kCVImageBufferChromaLocation_Left, kCVImageBufferChromaLocation_Center, kCVImageBufferChromaLocation_TopLeft, kCVImageBufferChromaLocation_Top,
      kCVImageBufferChromaLocation_BottomLeft, kCVImageBufferChromaLocation_Bottom,
    ]
    let place = CVBufferCopyAttachment(self, kCVImageBufferChromaLocationTopFieldKey, nil) as? String
    return Int32(places.firstIndex { $0 as String == place } ?? 0)
  }

  /// Draws into a BGRA buffer, or makes an image of it
  func withContext<Value>(_ space: CGColorSpace, _ body: (CGContext) -> Value?) throws -> Value {
    CVPixelBufferLockBaseAddress(self, [])
    defer { CVPixelBufferUnlockBaseAddress(self, []) }
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(self), width: CVPixelBufferGetWidth(self), height: CVPixelBufferGetHeight(self), bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(self), space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let value = body(context)
    else { throw RifeError(code: .failed, message: "no picture can be drawn in the colour space \(space)") }
    return value
  }
}

extension CGImage {
  func drawn(in space: CGColorSpace) throws -> CVPixelBuffer {
    let buffer = try CVPixelBuffer.blank(width, height, kCVPixelFormatType_32BGRA)
    try buffer.withContext(space) { context in
      let all = CGRect(x: 0, y: 0, width: width, height: height)
      context.setFillColor(gray: 0, alpha: 1)
      context.fill([all])
      context.draw(self, in: all)
      return ()
    }
    return buffer
  }
}
