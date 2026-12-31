import CRife
import Foundation

public enum Rife {
  /// The GPUs, the best one first, and last the processor where it can compute the network
  public static var devices: [Device] {
    let gpus = (0..<max(0, rife_gpu_count())).compactMap(Device.init)
    return gpus + [Device(RIFE_PROCESSOR)].compactMap { $0 }.filter { $0.missing == nil }
  }

  /// Of the engine
  public static let version = String(cString: rife_version())

  /// The default model, 11 MB, as models/models.json has it (tests/test_models.py compares them). It is not in the package: put the file into your app, or download it when the app needs it
  public static let model = URL(string: "https://github.com/playeriv65/rife.cpp/releases/download/models-20261230/rife-4.25-lite-enhanced-20261223.gguf")!
  public static let modelSHA256 = "272865839c49405985e58851e9ffaf49024c0d9509e14db5138dbd6403c9befb"
}

public struct Device: Sendable, Hashable, Identifiable {
  /// Stays the same when the order of the GPUs changes
  public let id: String
  public let name: String
  /// Why the engine does not run there; nil if it does
  public let missing: String?
  let index: Int32

  init?(_ index: Int32) {
    guard let gpu = rife_describe_gpu(index)?.pointee else { return nil }
    self.index = index
    id = String(cString: gpu.id)
    name = String(cString: gpu.name)
    missing = gpu.missing.map { String(cString: $0) }
  }
}

/// How large the picture is that the network sees, and how many of its blocks run: docs/levels.md
public struct Level: Sendable, Hashable, ExpressibleByStringLiteral {
  public let name: String

  public static let smooth: Level = "smooth"
  public static let balanced: Level = "balanced"
  public static let quality: Level = "quality"

  /// Also the lines of the network's picture and how many of its blocks run, such as "720-5" or "full-5"
  public init(stringLiteral name: String) { self.name = name }
}

public struct RifeError: LocalizedError, Sendable {
  /// As rife_status in rife.h
  public enum Code: UInt32, Sendable {
    case badArgument = 1
    case badModel, noDevice, failed, wrongPicture, busy
  }
  public let code: Code
  /// What the engine says
  public let message: String
  public var errorDescription: String? { message }

  /// Of the last call that failed in this thread
  static var last: RifeError { RifeError(code: Code(rawValue: rife_error_code().rawValue) ?? .failed, message: String(cString: rife_error())) }
}
