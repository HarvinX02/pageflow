import CoreGraphics
import Foundation

/// Runs on the video analysis queue. Timestamps must come from one monotonic clock.
struct AutoCaptureGate {
    static let minimumCaptureInterval: TimeInterval = 1.0
    private static let firstPageSettleTime: TimeInterval = 0.28
    private static let nextPageSettleTime: TimeInterval = 0.36

    struct Observation {
        let timestamp: TimeInterval
        /// Vision coordinates, ordered top-left, top-right, bottom-right, bottom-left.
        let corners: [CGPoint]
        /// Grayscale samples resampled into a page-relative grid.
        let fingerprint: [UInt8]
    }

    enum Outcome: Equatable {
        case searching
        case holdStill
        case waitingForTurn
        case capturing
        case captureNow
        case coolingDown
    }

    private struct Sample {
        let timestamp: TimeInterval
        let corners: [CGPoint]
        let fingerprint: [UInt8]
    }

    private var previous: Sample?
    private var stableSince: TimeInterval?
    private var stableFrames = 0
    private var missingFrames = 0
    private var capturedFingerprint: [UInt8]?
    private var pendingFingerprint: [UInt8]?
    private var sawTurn = false
    private var sawPhysicalTurn = false
    private var captureInProgress = false
    private var cooldownUntil: TimeInterval = -.infinity

    mutating func reset(preservingCooldown: Bool = true) {
        let deadline = cooldownUntil
        self = AutoCaptureGate()
        if preservingCooldown { cooldownUntil = deadline }
    }

    mutating func pause() {
        previous = nil
        stableSince = nil
        stableFrames = 0
        missingFrames = 0
        sawTurn = false
        sawPhysicalTurn = false
    }

    mutating func observe(_ observation: Observation?, autoEnabled: Bool) -> Outcome {
        guard let observation,
              observation.corners.count == 4,
              !observation.fingerprint.isEmpty,
              pageArea(observation.corners) >= 0.12 else {
            missingFrames += 1
            if missingFrames >= 2 {
                previous = nil
                stableSince = nil
                stableFrames = 0
                if capturedFingerprint != nil { sawTurn = true; sawPhysicalTurn = true }
            }
            return captureInProgress ? .capturing : .searching
        }

        missingFrames = 0
        let current = Sample(
            timestamp: observation.timestamp,
            corners: observation.corners,
            fingerprint: observation.fingerprint
        )

        if let previous {
            let cornerMotion = maximumCornerMotion(previous.corners, current.corners)
            let imageMotion = fingerprintDistance(previous.fingerprint, current.fingerprint)
            if cornerMotion > 0.03 || imageMotion > 0.075 || current.timestamp < previous.timestamp {
                stableSince = current.timestamp
                stableFrames = 1
                if capturedFingerprint != nil && (cornerMotion > 0.045 || imageMotion > 0.095) {
                    sawTurn = true
                }
                if capturedFingerprint != nil && (cornerMotion > 0.07 || imageMotion > 0.15) {
                    sawPhysicalTurn = true
                }
            } else {
                stableFrames += 1
            }
        } else {
            stableSince = current.timestamp
            stableFrames = 1
        }
        previous = current

        if captureInProgress { return .capturing }

        if let capturedFingerprint {
            let difference = fingerprintDistance(capturedFingerprint, current.fingerprint)
            if difference > 0.085 { sawTurn = true }
            if difference < 0.008 && stableFrames >= 3 {
                sawTurn = false
                sawPhysicalTurn = false
            }
            // Similar book layouts need less residual change after an observed page turn.
            // Without that evidence, small exposure/contrast shifts cannot release the gate.
            let requiredDifference = sawPhysicalTurn ? 0.016 : 0.04
            if !sawTurn || difference < requiredDifference { return .waitingForTurn }
        }

        guard autoEnabled else { return .waitingForTurn }
        // Keep observing the page turn during the interval; resume automatically at its end.
        guard current.timestamp >= cooldownUntil else { return .coolingDown }
        guard let stableSince,
              current.timestamp - stableSince >= (capturedFingerprint == nil
                ? Self.firstPageSettleTime : Self.nextPageSettleTime),
              stableFrames >= 3 else {
            return .holdStill
        }

        pendingFingerprint = current.fingerprint
        captureInProgress = true
        sawTurn = false
        sawPhysicalTurn = false
        return .captureNow
    }

    mutating func beginManualCapture(at timestamp: TimeInterval) -> Bool {
        guard !captureInProgress, timestamp.isFinite, timestamp >= cooldownUntil else { return false }
        captureInProgress = true
        pendingFingerprint = previous?.fingerprint
        sawTurn = false
        sawPhysicalTurn = false
        return true
    }

    mutating func finishCapture(success: Bool, at timestamp: TimeInterval) {
        guard captureInProgress else { return }
        if success {
            cooldownUntil = timestamp + Self.minimumCaptureInterval
            if let pendingFingerprint { capturedFingerprint = pendingFingerprint }
        }
        if let capturedFingerprint, let previous {
            sawTurn = sawTurn || fingerprintDistance(capturedFingerprint, previous.fingerprint) > 0.085
        }
        pendingFingerprint = nil
        captureInProgress = false
        stableSince = previous?.timestamp
        stableFrames = previous == nil ? 0 : 1
    }

    private func maximumCornerMotion(_ lhs: [CGPoint], _ rhs: [CGPoint]) -> CGFloat {
        zip(lhs, rhs).map { a, b in hypot(a.x - b.x, a.y - b.y) }.max() ?? 1
    }

    private func pageArea(_ corners: [CGPoint]) -> CGFloat {
        let doubled = zip(corners, Array(corners.dropFirst()) + [corners[0]])
            .reduce(CGFloat.zero) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
        return abs(doubled) / 2
    }

    /// Removing the mean makes auto-exposure changes less likely to count as a new page.
    private func fingerprintDistance(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 1 }
        let leftMean = Double(lhs.reduce(0) { $0 + Int($1) }) / Double(lhs.count)
        let rightMean = Double(rhs.reduce(0) { $0 + Int($1) }) / Double(rhs.count)
        let total = zip(lhs, rhs).reduce(0.0) { total, pair in
            total + abs((Double(pair.0) - leftMean) - (Double(pair.1) - rightMean))
        }
        return total / (Double(lhs.count) * 255)
    }
}
