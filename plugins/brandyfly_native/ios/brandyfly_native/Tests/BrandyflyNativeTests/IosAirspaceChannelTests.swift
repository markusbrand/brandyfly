import Flutter
import Foundation
import XCTest
@testable import brandyfly_native

final class IosAirspaceChannelTests: XCTestCase {
  @MainActor
  func testNilOpenLeavesRuntimeUnavailable() throws {
    let openerCalled = expectation(description: "injected runtime opener called")
    let channel = IosAirspaceChannel(openRuntime: { _ in
      openerCalled.fulfill()
      return nil
    })
    defer { channel.detach() }

    func dispatch(
      _ method: IosAirspaceChannel.Method,
      arguments: Any? = nil,
      file: StaticString = #filePath,
      line: UInt = #line
    ) throws -> [String: Any] {
      let replied = expectation(description: "reply to \(method.rawValue)")
      var response: Any?
      channel.dispatch(method, arguments: arguments) {
        response = $0
        replied.fulfill()
      }
      wait(for: [replied], timeout: 5)
      return try XCTUnwrap(
        response as? [String: Any],
        "\(method.rawValue) reply: \(String(describing: response))",
        file: file,
        line: line
      )
    }

    let opened = try dispatch(.open)
    wait(for: [openerCalled], timeout: 5)
    XCTAssertEqual(opened["status"] as? String, "UNAVAILABLE")

    let openAir = """
      AC R
      AN Nearby West
      AL 100 M MSL
      AH 1000 M MSL
      DP -0.01 -0.02
      DP -0.01 -0.003
      DP 0.01 -0.003
      DP 0.01 -0.02
      """
    let bytes = FlutterStandardTypedData(bytes: Data(openAir.utf8))
    let replaced = try dispatch(.replace, arguments: bytes)
    XCTAssertEqual(replaced["status"] as? String, "UNAVAILABLE")

    let evaluation = try dispatch(.evaluate, arguments: [
      "timestampMs": Int64(1_700_000_000_000),
      "latitude": 0.0,
      "longitude": -0.01,
      "altitudeM": 800.0,
      "altitudeReference": "MSL",
      "trackHeadingDeg": 90.0,
      "groundspeedMps": 10.0,
      "glideRatio": 10.0,
    ] as [String: Any])
    XCTAssertTrue(evaluation["datasetGeneration"] is NSNull)
    let proximity = try XCTUnwrap(evaluation["proximity"] as? [String: Any])
    XCTAssertEqual(proximity["available"] as? Bool, false)
    XCTAssertTrue(proximity["alertLevel"] is NSNull, "Unavailable proximity must not report CLEAR")
    XCTAssertTrue(proximity["candidate"] is NSNull)
    let projection = try XCTUnwrap(evaluation["projection"] as? [String: Any])
    XCTAssertEqual(projection["status"] as? String, "UNAVAILABLE")
    XCTAssertTrue(projection["intersection"] is NSNull)

    let cleared = try dispatch(.clear)
    XCTAssertEqual(cleared["status"] as? String, "UNAVAILABLE", "Must not report CLEARED without a runtime")
  }
}
