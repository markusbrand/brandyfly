import CoreFoundation
import Dispatch
import Flutter
import Foundation

/// One v1 dispatcher per engine attachment. Only its worker touches the runtime.
final class IosAirspaceChannel {
  enum Method: String {
    case open = "airspaceRuntimeOpen"
    case replace = "airspaceRuntimeReplaceOpenAir"
    case evaluate = "airspaceRuntimeEvaluate"
    case clear = "airspaceRuntimeClear"
  }

  private struct BadArguments: Error {
    let message: String
    init(_ message: String) { self.message = message }
  }

  private let worker = DispatchQueue(label: "brandyfly-airspace")
  private let openRuntime: (DispatchQueue) -> IosAirspaceNative?
  private var runtime: IosAirspaceNative? // Worker only.
  private let detachLock = NSLock()
  private var detached = false

  // The internal opener can return nil in tests without adding a channel toggle.
  init(openRuntime: @escaping (DispatchQueue) -> IosAirspaceNative? = IosAirspaceNative.open(on:)) {
    self.openRuntime = openRuntime
  }

  private var isDetached: Bool {
    detachLock.lock()
    defer { detachLock.unlock() }
    return detached
  }

  // Flutter dispatches calls and engine lifecycle callbacks on the platform thread.
  func dispatch(_ method: Method, arguments: Any?, result: @escaping FlutterResult) {
    worker.async { [weak self] in
      guard let self, !self.isDetached else { return }
      let reply: Any
      do {
        reply = try self.dispatchOnWorker(method, arguments: arguments)
      } catch {
        let message = (error as? BadArguments)?.message ?? "Invalid airspace runtime arguments"
        reply = FlutterError(code: "bad_arguments", message: message, details: nil)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.isDetached else { return }
        result(reply)
      }
    }
  }

  func detach() {
    detachLock.lock()
    defer { detachLock.unlock() }
    guard !detached else { return }
    detached = true
    // Queued calls skip work; an in-flight call finishes before close.
    worker.async {
      self.runtime?.close()
      self.runtime = nil
    }
  }

  private func dispatchOnWorker(_ method: Method, arguments: Any?) throws -> [String: Any] {
    switch method {
    case .open:
      guard Self.isNull(arguments) else { throw BadArguments("Expected no arguments") }
      if runtime == nil { runtime = openRuntime(worker) }
      return ["status": runtime == nil ? "UNAVAILABLE" : "AVAILABLE"]
    case .replace:
      let bytes: Data?
      if Self.isNull(arguments) {
        bytes = nil
      } else if let typedData = arguments as? FlutterStandardTypedData, typedData.type == .uInt8 {
        bytes = typedData.data
      } else {
        // A malformed selection must not leave the old dataset active.
        runtime?.clear()
        throw BadArguments("Expected OpenAir bytes or null")
      }
      switch runtime?.replaceOpenAir(bytes) ?? .unavailable {
      case .loaded: return ["status": "LOADED"]
      case .rejected: return ["status": "REJECTED"]
      case .unavailable: return ["status": "UNAVAILABLE"]
      }
    case .evaluate:
      let input = try Self.parseInput(arguments)
      return encodeEvaluation(runtime?.evaluate(input))
    case .clear:
      guard Self.isNull(arguments) else { throw BadArguments("Expected no arguments") }
      guard let runtime else { return ["status": "UNAVAILABLE"] }
      runtime.clear()
      return ["status": "CLEARED"]
    }
  }

  private static let inputKeys: Set<String> = [
    "timestampMs", "latitude", "longitude", "altitudeM", "altitudeReference", "qnhHpa",
    "terrainElevationMsl", "trackHeadingDeg", "groundspeedMps", "glideRatio",
  ]

  private static func isNull(_ value: Any?) -> Bool {
    value == nil || value is NSNull
  }

  private static func codecNumber(_ value: Any?) -> NSNumber? {
    // Swift numeric casts can coerce booleans and integral doubles to integers.
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else {
      return nil
    }
    return number
  }

  private static func codecInteger(_ number: NSNumber) -> Int64? {
    // Foundation can narrow the stored type of a small codec integer.
    switch String(cString: number.objCType) {
    case "c", "s", "i", "l", "q", "C", "S", "I", "L", "Q": return Int64(exactly: number)
    default: return nil
    }
  }

  private static func parseInput(_ arguments: Any?) throws -> IosAirspaceNative.Input {
    guard let fields = arguments as? [String: Any] else {
      throw BadArguments("Expected an evaluation input map")
    }
    guard fields.keys.allSatisfy(inputKeys.contains) else {
      throw BadArguments("Unknown evaluation input key")
    }
    guard let number = codecNumber(fields["timestampMs"]), let timestamp = codecInteger(number) else {
      throw BadArguments("timestampMs must be an integer")
    }

    let reference: IosAirspaceNative.AltitudeReference
    if isNull(fields["altitudeReference"]) {
      reference = .unknown
    } else {
      switch fields["altitudeReference"] as? String {
      case "UNKNOWN": reference = .unknown
      case "MSL": reference = .msl
      case "STANDARD_PRESSURE": reference = .standardPressure
      default: throw BadArguments("Invalid altitudeReference")
      }
    }

    func optionalNumber(_ key: String) throws -> Double? {
      let value = fields[key]
      if isNull(value) { return nil }
      guard let number = codecNumber(value),
            String(cString: number.objCType) == "d" || codecInteger(number) != nil else {
        throw BadArguments("\(key) must be a number or null")
      }
      let double = number.doubleValue
      guard double.isFinite else { throw BadArguments("\(key) must be finite") }
      return double
    }

    return try IosAirspaceNative.Input(
      timestampMs: UInt64(bitPattern: timestamp),
      latitude: optionalNumber("latitude"),
      longitude: optionalNumber("longitude"),
      altitudeM: optionalNumber("altitudeM"),
      altitudeReference: reference,
      qnhHpa: optionalNumber("qnhHpa"),
      terrainElevationMsl: optionalNumber("terrainElevationMsl"),
      trackHeadingDeg: optionalNumber("trackHeadingDeg"),
      groundspeedMps: optionalNumber("groundspeedMps"),
      glideRatio: optionalNumber("glideRatio")
    )
  }

  private static func codecValue<T>(_ value: T?) -> Any {
    if let value { return value }
    return NSNull()
  }

  private func encodeEvaluation(_ evaluation: IosAirspaceNative.Evaluation?) -> [String: Any] {
    let generation = evaluation?.datasetGeneration
    func identity(_ index: UInt32) -> [String: Any] {
      func text(_ field: IosAirspaceNative.IdentityField) -> Any {
        Self.codecValue(generation.flatMap {
          runtime?.candidateText(generation: $0, index: index, field: field)
        })
      }
      return ["id": text(.id), "displayName": text(.displayName), "classLabel": text(.classLabel)]
    }

    let alertLevel: String?
    switch evaluation?.alertLevel {
    case .clear?: alertLevel = "CLEAR"
    case .advisory?: alertLevel = "ADVISORY"
    case .warning?: alertLevel = "WARNING"
    case .violation?: alertLevel = "VIOLATION"
    case nil: alertLevel = nil
    }
    let candidate = (evaluation?.candidate).map { candidate -> [String: Any] in
      [
        "index": Int64(candidate.index),
        "identity": identity(candidate.index),
        "horizontalSeparationM": candidate.horizontalSeparationM,
        "verticalSeparationM": candidate.verticalSeparationM,
        "total3dDistanceM": candidate.total3dDistanceM,
        "insideHorizontal": candidate.insideHorizontal,
        "insideVertical": candidate.insideVertical,
        "floorMslM": candidate.floorMslM,
        "ceilingMslM": candidate.ceilingMslM,
      ]
    }
    let projectionStatus: String
    switch evaluation?.projectionStatus ?? .unavailable {
    case .unavailable: projectionStatus = "UNAVAILABLE"
    case .noIntersection: projectionStatus = "NO_INTERSECTION"
    case .intersection: projectionStatus = "INTERSECTION"
    }
    let intersection = (evaluation?.intersection).map { intersection -> [String: Any] in
      [
        "index": Int64(intersection.index),
        "identity": identity(intersection.index),
        "entryDistanceM": intersection.entryDistanceM,
        "timeToEntryS": intersection.timeToEntryS,
      ]
    }
    return [
      "datasetGeneration": Self.codecValue(generation.map { Int64(bitPattern: $0) }),
      "proximity": [
        "available": evaluation?.proximityAvailable ?? false,
        "alertLevel": Self.codecValue(alertLevel),
        "candidate": Self.codecValue(candidate),
      ],
      "projection": [
        "status": projectionStatus,
        "intersection": Self.codecValue(intersection),
      ],
    ]
  }
}
