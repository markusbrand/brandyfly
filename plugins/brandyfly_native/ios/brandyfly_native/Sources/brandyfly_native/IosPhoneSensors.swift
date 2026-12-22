import CoreLocation
import CoreMotion
import Flutter
import UIKit

// Core Location delivers at its OS-managed fix cadence. Core Motion runs on a
// serial worker; coalesce its pending UI events if the platform thread is busy.
final class IosPhoneSensors: NSObject, FlutterStreamHandler, CLLocationManagerDelegate {
  private let location = CLLocationManager()
  private let altimeter = CMAltimeter()
  private let motionQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "brandyfly-phone-pressure"
    queue.maxConcurrentOperationCount = 1
    return queue
  }()
  private var sink: FlutterEventSink?
  private var inForeground = false
  private var locationRunning = false
  private var locationStartedAt = Date.distantFuture
  private var lastFix = Date.distantPast
  private var lastLocationStatus: String?
  private var requestedLocation = false
  private var locationProbe = 0
  private var pressureDelivery: LatestPressureDelivery?

  override init() {
    super.init()
    location.delegate = self
    location.desiredAccuracy = kCLLocationAccuracyBest
    location.activityType = .otherNavigation
    location.pausesLocationUpdatesAutomatically = false
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(activate),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(deactivate),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
    location.stopUpdatingLocation()
    altimeter.stopRelativeAltitudeUpdates()
  }

  static func clockNanos() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    if UIApplication.shared.applicationState == .active {
      activate()
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    deactivate()
    return nil
  }

  @objc private func activate() {
    guard sink != nil else { return }
    inForeground = true
    if pressureDelivery == nil { startPressure() }
    refreshLocation()
  }

  @objc private func deactivate() {
    guard inForeground else { return }
    inForeground = false
    locationProbe += 1
    stopLocation()
    altimeter.stopRelativeAltitudeUpdates()
    pressureDelivery = nil
    status("gnss", "interrupted")
    status("barometric", "interrupted")
    lastLocationStatus = nil
  }

  private func status(_ domain: String, _ state: String) {
    sink?(Self.event(domain, state, Self.clockNanos()))
  }

  private func locationStatus(_ state: String) {
    guard lastLocationStatus != state else { return }
    lastLocationStatus = state
    status("gnss", state)
  }

  private static func event(_ domain: String, _ state: String, _ time: Int64) -> [String: Any] {
    ["domain": domain, "source": "phone", "status": state, "capturedAtNanos": time]
  }

  private func refreshLocation() {
    guard inForeground else { return }
    locationProbe += 1
    let probe = locationProbe
    // Apple's locationServicesEnabled() may block on the system service.
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let enabled = CLLocationManager.locationServicesEnabled()
      DispatchQueue.main.async { [weak self] in
        guard let self, self.inForeground, self.locationProbe == probe else { return }
        self.configureLocation(enabled: enabled)
      }
    }
  }

  private func configureLocation(enabled: Bool) {
    guard enabled else {
      stopLocation()
      locationStatus("disabled")
      return
    }
    switch location.authorizationStatus {
    case .notDetermined:
      stopLocation()
      locationStatus("permissionDenied")
      guard !requestedLocation,
            Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil else { return }
      requestedLocation = true
      location.requestWhenInUseAuthorization()
    case .authorizedWhenInUse, .authorizedAlways:
      guard location.accuracyAuthorization == .fullAccuracy else {
        stopLocation()
        locationStatus("permissionDenied")
        return
      }
      guard !locationRunning else { return }
      lastFix = .distantPast
      locationStartedAt = Date()
      locationRunning = true
      locationStatus("waiting")
      location.startUpdatingLocation()
    case .denied, .restricted:
      stopLocation()
      locationStatus("permissionDenied")
    @unknown default:
      stopLocation()
      locationStatus("unsupported")
    }
  }

  private func stopLocation() {
    guard locationRunning else { return }
    locationRunning = false
    location.stopUpdatingLocation()
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    refreshLocation()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard inForeground, locationRunning,
          manager.accuracyAuthorization == .fullAccuracy,
          let fix = locations.last, fix.timestamp >= locationStartedAt,
          fix.timestamp > lastFix else { return }
    let age = Date().timeIntervalSince(fix.timestamp)
    let clock = Self.clockNanos()
    guard age.isFinite, age >= 0, age < Double(clock) / 1e9 else { return }
    lastFix = fix.timestamp
    let captured = clock - Int64(age * 1e9)
    guard CLLocationCoordinate2DIsValid(fix.coordinate), fix.horizontalAccuracy.isFinite,
          fix.horizontalAccuracy >= 0 else {
      sink?(Self.event("gnss", "invalid", captured))
      return
    }
    var event = Self.event("gnss", "sample", captured)
    event["latitude"] = fix.coordinate.latitude
    event["longitude"] = fix.coordinate.longitude
    if fix.verticalAccuracy >= 0 && fix.altitude.isFinite { event["gnssAltitudeMeters"] = fix.altitude }
    if fix.speed.isFinite && fix.speed >= 0 { event["groundSpeedMps"] = fix.speed }
    if (0..<360).contains(fix.course) { event["courseDegrees"] = fix.course }
    sink?(event)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard inForeground, locationRunning else { return }
    if (error as? CLError)?.code == .denied {
      stopLocation()
      locationStatus("permissionDenied")
      refreshLocation()
    }
    // .locationUnknown is transient. Wait for the next OS fix; the most
    // recent valid fix expires independently on the consumer watchdog.
  }

  private func startPressure() {
    guard CMAltimeter.isRelativeAltitudeAvailable() else {
      status("barometric", "missingHardware")
      return
    }
    let auth = CMAltimeter.authorizationStatus()
    guard auth != .denied, auth != .restricted,
          Bundle.main.object(forInfoDictionaryKey: "NSMotionUsageDescription") != nil else {
      status("barometric", "permissionDenied")
      return
    }
    let delivery = LatestPressureDelivery()
    delivery.deliver = { [weak self, weak delivery] event in
      guard let self, let delivery, self.pressureDelivery === delivery else { return }
      self.sink?(event)
    }
    pressureDelivery = delivery
    status("barometric", "waiting")
    // CMLogItem timestamps are seconds of uptime, not wall-clock dates.
    let startedAt = Double(Self.clockNanos()) / 1e9
    let vario = PhonePressureVario()
    altimeter.startRelativeAltitudeUpdates(to: motionQueue) { [weak delivery] data, error in
      guard let delivery else { return }
      let clock = Self.clockNanos()
      if error != nil {
        vario.reset()
        let auth = CMAltimeter.authorizationStatus()
        let reason = (auth == .denied || auth == .restricted) ? "permissionDenied" : "interrupted"
        delivery.offer(Self.event("barometric", reason, clock))
        return
      }
      guard let data, data.timestamp >= startedAt,
            data.timestamp <= Double(clock) / 1e9 else { return }
      let captured = Int64(data.timestamp * 1e9)
      let hPa = data.pressure.doubleValue * 10 // Core Motion reports kPa.
      guard (300...1200).contains(hPa) else {
        vario.reset()
        delivery.offer(Self.event("barometric", "invalid", captured))
        return
      }
      var event = Self.event("barometric", "sample", captured)
      event["altitudeReference"] = "standardPressure"
      event.merge(vario.values(pressure: hPa, time: data.timestamp)) { _, measured in measured }
      delivery.offer(event)
    }
  }
}

// Serial Core Motion worker only. Do not mix this pressure baseline with
// accessory altitude or derive climb across a pause or invalid reading.
private final class PhonePressureVario {
  private var previous: (time: Double, altitude: Double)?
  private var climb: Double?

  func reset() { previous = nil; climb = nil }

  func values(pressure: Double, time: Double) -> [String: Double] {
    let altitude = 44330.0 * (1.0 - pow(pressure / 1013.25, 0.190294957))
    let last = previous
    previous = (time, altitude)
    if let last {
      let dt = time - last.time
      let raw = (altitude - last.altitude) / dt
      climb = (dt > 0 && dt < 5 && raw.isFinite && abs(raw) <= 50)
        ? climb.map { $0 + (raw - $0) * (1.0 - exp(-dt / 0.8)) } ?? raw : nil
    } else {
      climb = nil
    }
    var values = ["pressureHpa": pressure, "baroAltitudeMeters": altitude]
    if let climb { values["climbMps"] = climb }
    return values
  }
}

private final class LatestPressureDelivery {
  var deliver: (([String: Any]) -> Void)?
  private let lock = NSLock()
  private var latest: [String: Any]?

  func offer(_ event: [String: Any]) {
    lock.lock()
    let pending = latest != nil
    latest = event
    lock.unlock()
    guard !pending else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.lock.lock()
      let event = self.latest
      self.latest = nil
      self.lock.unlock()
      if let event { self.deliver?(event) }
    }
  }
}
