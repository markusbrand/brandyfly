import BrandyflyAirspace
import Dispatch
import Foundation

/// Owns one production evaluator. The caller supplies a serial worker and uses it
/// for open, all operations, and explicit close. No Rust handle leaves this wrapper.
final class IosAirspaceNative {
  enum AltitudeReference: UInt8 {
    case unknown = 0, msl = 1, standardPressure = 2
  }

  enum LoadStatus: UInt8 {
    case unavailable = 0, loaded = 1, rejected = 2
  }

  enum AlertLevel: UInt8 {
    case clear = 0, advisory = 1, warning = 2, violation = 3
  }

  enum ProjectionStatus: UInt8 {
    case unavailable = 0, noIntersection = 1, intersection = 2
  }

  enum IdentityField: UInt8 {
    case id = 0, displayName = 1, classLabel = 2
  }

  /// Nil denotes missing input; zero is a value, including for terrain.
  struct Input {
    var timestampMs: UInt64
    var latitude: Double? = nil
    var longitude: Double? = nil
    var altitudeM: Double? = nil
    var altitudeReference: AltitudeReference = .unknown
    var qnhHpa: Double? = nil
    var terrainElevationMsl: Double? = nil
    var trackHeadingDeg: Double? = nil
    var groundspeedMps: Double? = nil
    var glideRatio: Double? = nil

    fileprivate var nativeInput: AirspaceRuntimeInput {
      // Presence bits in flight_core; a position is present only as a pair.
      var present: UInt32 = 0
      if latitude != nil && longitude != nil { present |= 1 << 0 }
      if altitudeM != nil { present |= 1 << 1 }
      if qnhHpa != nil { present |= 1 << 2 }
      if terrainElevationMsl != nil { present |= 1 << 3 }
      if trackHeadingDeg != nil { present |= 1 << 4 }
      if groundspeedMps != nil { present |= 1 << 5 }
      if glideRatio != nil { present |= 1 << 6 }

      return AirspaceRuntimeInput(
        latitude: latitude ?? .nan,
        longitude: longitude ?? .nan,
        altitude_m: altitudeM ?? .nan,
        qnh_hpa: qnhHpa ?? .nan,
        terrain_elevation_msl: terrainElevationMsl ?? .nan,
        track_heading_deg: trackHeadingDeg ?? .nan,
        groundspeed_mps: groundspeedMps ?? .nan,
        glide_ratio: glideRatio ?? .nan,
        timestamp_ms: timestampMs,
        present: present,
        altitude_reference: altitudeReference.rawValue
      )
    }
  }

  struct Candidate {
    let index: UInt32
    let horizontalSeparationM: Double
    let verticalSeparationM: Double
    let total3dDistanceM: Double
    let insideHorizontal: Bool
    let insideVertical: Bool
    let floorMslM: Double
    let ceilingMslM: Double
  }

  struct Intersection {
    let index: UInt32
    let entryDistanceM: Double
    let timeToEntryS: Double
  }

  struct Evaluation {
    let datasetGeneration: UInt64
    let alertLevel: AlertLevel?
    let candidate: Candidate?
    let projectionStatus: ProjectionStatus
    let intersection: Intersection?

    var proximityAvailable: Bool { alertLevel != nil }
  }

  private let worker: DispatchQueue
  private var handle: OpaquePointer?

  private init(worker: DispatchQueue, handle: OpaquePointer) {
    self.worker = worker
    self.handle = handle
  }

  /// Nil from Rust means the evaluator is unavailable.
  static func open(on worker: DispatchQueue) -> IosAirspaceNative? {
    dispatchPrecondition(condition: .onQueue(worker))
    guard let handle = airspace_runtime_open() else { return nil }
    return IosAirspaceNative(worker: worker, handle: handle)
  }

  deinit {
    // Last release can happen off-worker. Transfer any remaining handle to the
    // worker for destruction, without capturing self or sending a Swift pointer.
    if let handle {
      let address = UInt(bitPattern: handle)
      worker.async { airspace_runtime_close(OpaquePointer(bitPattern: address)) }
    }
  }

  func close() {
    dispatchPrecondition(condition: .onQueue(worker))
    guard let handle else { return }
    self.handle = nil
    airspace_runtime_close(handle)
  }

  /// Replace with configured UTF-8 bytes, or nil for missing or unreadable configuration.
  func replaceOpenAir(_ bytes: Data?) -> LoadStatus {
    dispatchPrecondition(condition: .onQueue(worker))
    guard let handle else { return .unavailable }
    let status: UInt8
    if let bytes {
      if bytes.isEmpty {
        // A selected empty file is rejected by Rust, not treated as missing.
        var empty: UInt8 = 0
        status = airspace_runtime_replace_openair(handle, &empty, 0)
      } else {
        status = bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
          airspace_runtime_replace_openair(
            handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count
          )
        }
      }
    } else {
      status = airspace_runtime_replace_openair(handle, nil, 0)
    }
    return LoadStatus(rawValue: status) ?? .unavailable
  }

  func clear() {
    dispatchPrecondition(condition: .onQueue(worker))
    if let handle { airspace_runtime_clear(handle) }
  }

  /// Nil means closed. A live evaluator reports proximity and projection independently.
  func evaluate(_ input: Input) -> Evaluation? {
    dispatchPrecondition(condition: .onQueue(worker))
    guard let handle else { return nil }
    let output = airspace_runtime_evaluate(handle, input.nativeInput)
    let alert = output.proximity_available == 1 ? AlertLevel(rawValue: output.alert_level) : nil
    let projection = ProjectionStatus(rawValue: output.projection_status) ?? .unavailable

    let candidate: Candidate?
    if alert != nil && output.candidate_index != 0 {
      candidate = Candidate(
        index: output.candidate_index,
        horizontalSeparationM: output.horizontal_separation_m,
        verticalSeparationM: output.vertical_separation_m,
        total3dDistanceM: output.total_3d_distance_m,
        insideHorizontal: output.is_inside_horizontal != 0,
        insideVertical: output.is_inside_vertical != 0,
        floorMslM: output.floor_msl_m,
        ceilingMslM: output.ceiling_msl_m
      )
    } else {
      candidate = nil
    }

    let intersection = projection == .intersection ? Intersection(
      index: output.projected_candidate_index,
      entryDistanceM: output.projected_entry_distance_m,
      timeToEntryS: output.projected_time_to_entry_s
    ) : nil

    return Evaluation(
      datasetGeneration: output.dataset_generation,
      alertLevel: alert,
      candidate: candidate,
      projectionStatus: projection,
      intersection: intersection
    )
  }

  /// Indices from either result are one-based and scoped to this runtime and generation.
  func candidateText(generation: UInt64, index: UInt32, field: IdentityField) -> String? {
    dispatchPrecondition(condition: .onQueue(worker))
    guard let handle, index != 0 else { return nil }
    let length = airspace_runtime_candidate_text(handle, generation, index, field.rawValue, nil, 0)
    guard length > 0 else { return nil }

    // Rust returns a byte count and copies UTF-8 without a terminator.
    var bytes = [UInt8](repeating: 0, count: length)
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      airspace_runtime_candidate_text(
        handle, generation, index, field.rawValue, buffer.baseAddress, buffer.count
      )
    }
    guard copied == length else { return nil }
    return String(bytes: bytes, encoding: .utf8)
  }
}
