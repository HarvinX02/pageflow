import CoreGraphics
import XCTest
@testable import PageFlow

final class AutoCaptureGateTests: XCTestCase {
    private let page = [
        CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.9, y: 0.9),
        CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.1, y: 0.1)
    ]

    private func fingerprint(divisor: Int) -> [UInt8] {
        (0..<256).map { $0 % divisor == 0 ? 25 : 220 }
    }

    private func frame(_ time: TimeInterval, fingerprint: [UInt8], corners: [CGPoint]? = nil)
        -> AutoCaptureGate.Observation {
        .init(timestamp: time, corners: corners ?? page, fingerprint: fingerprint)
    }

    func testCapturesStablePageOnceAndWaitsForDifferentPage() {
        var gate = AutoCaptureGate()
        let first = fingerprint(divisor: 7)
        let second = fingerprint(divisor: 11)

        XCTAssertEqual(gate.observe(frame(0, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.15, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.30, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.50, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true)

        XCTAssertEqual(gate.observe(frame(0.65, fingerprint: first), autoEnabled: true), .waitingForTurn)
        XCTAssertEqual(gate.observe(nil, autoEnabled: true), .searching)
        XCTAssertEqual(gate.observe(nil, autoEnabled: true), .searching)
        XCTAssertEqual(gate.observe(frame(1.0, fingerprint: first), autoEnabled: true), .waitingForTurn)

        XCTAssertEqual(gate.observe(frame(1.2, fingerprint: second), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(1.35, fingerprint: second), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(1.5, fingerprint: second), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(1.7, fingerprint: second), autoEnabled: true), .captureNow)
    }

    func testMovementRestartsStabilityTimer() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        let moved = page.map { CGPoint(x: $0.x + 0.04, y: $0.y) }

        XCTAssertEqual(gate.observe(frame(0, fingerprint: image), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.2, fingerprint: image), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.4, fingerprint: image, corners: moved), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.6, fingerprint: image, corners: moved), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.9, fingerprint: image, corners: moved), autoEnabled: true), .captureNow)
    }

    func testManualCaptureBlocksAutomaticDuplicate() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        _ = gate.observe(frame(0, fingerprint: image), autoEnabled: false)
        XCTAssertTrue(gate.beginManualCapture())
        XCTAssertFalse(gate.beginManualCapture())
        gate.finishCapture(success: true)

        XCTAssertEqual(gate.observe(frame(0.6, fingerprint: image), autoEnabled: true), .waitingForTurn)
    }
}
