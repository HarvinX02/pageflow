import CoreGraphics
import Foundation

/// Runs on the video analysis queue. Timestamps must come from one monotonic clock.
struct AutoCaptureGate {
    static let minimumCaptureInterval: TimeInterval = 1.5
    static let minimumPageArea: CGFloat = 0.12
    private static let firstPageSettleTime: TimeInterval = 0.28
    private static let nextPageSettleTime: TimeInterval = 0.48
    private static let contentChangeSettleTime: TimeInterval = 0.90

    struct Observation {
        let timestamp: TimeInterval
        /// Vision coordinates, ordered top-left, top-right, bottom-right, bottom-left.
        let corners: [CGPoint]
        /// Grayscale samples resampled into a page-relative grid.
        let fingerprint: [UInt8]
        var textOpening: String?
        var cameraIsFocusing: Bool = false

        init(timestamp: TimeInterval, corners: [CGPoint], fingerprint: [UInt8],
             textOpening: String? = nil, cameraIsFocusing: Bool = false) {
            self.timestamp = timestamp
            self.corners = corners
            self.fingerprint = fingerprint
            self.textOpening = textOpening
            self.cameraIsFocusing = cameraIsFocusing
        }
    }

    enum Outcome: Equatable {
        case searching
        case holdStill
        case waitingForTurn
        case capturing
        case captureNow
        case coolingDown
    }

    enum WaitingReason: Equatable {
        case noPage, pageTooSmall, cornersMoving, contentsMoving, focusing
        case stabilizing, unchangedPage, disabled, coolingDown, capturing
    }
    private(set) var waitingReason = WaitingReason.noPage

    private struct Sample {
        let timestamp: TimeInterval
        let corners: [CGPoint]
        let fingerprint: [UInt8]
        let textOpening: String?
    }

    private var previous: Sample?
    private var stableSince: TimeInterval?
    private var stableFrames = 0
    private var missingFrames = 0
    private var capturedFingerprint: [UInt8]?
    private var capturedOpenings = [String]()
    private var pendingFingerprint: [UInt8]?
    private var pendingOpening: String?
    private var sawTurn = false
    private var sawPhysicalTurn = false
    private var contentChangeSince: TimeInterval?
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
        contentChangeSince = nil
    }

    mutating func observe(_ observation: Observation?, autoEnabled: Bool) -> Outcome {
        guard let observation,
              observation.corners.count == 4,
              !observation.fingerprint.isEmpty,
              Self.pageArea(observation.corners) >= Self.minimumPageArea else {
            waitingReason = observation.map {
                $0.corners.count == 4 && !$0.fingerprint.isEmpty ? .pageTooSmall : .noPage
            } ?? .noPage
            missingFrames += 1
            contentChangeSince = nil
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
            fingerprint: observation.fingerprint,
            textOpening: normalizedOpening(observation.textOpening)
        )

        var movementReason: WaitingReason?
        if let previous {
            let cornerMotion = maximumCornerMotion(previous.corners, current.corners)
            let imageMotion = fingerprintDistance(previous.fingerprint, current.fingerprint)
            if cornerMotion > 0.03 || imageMotion > 0.075 || current.timestamp < previous.timestamp {
                movementReason = cornerMotion > 0.03 ? .cornersMoving : .contentsMoving
                if observation.cameraIsFocusing { movementReason = .focusing }
                stableSince = current.timestamp
                stableFrames = 1
                contentChangeSince = nil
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

        if captureInProgress { waitingReason = .capturing; return .capturing }

        if let capturedFingerprint {
            let difference = fingerprintDistance(capturedFingerprint, current.fingerprint)
            let repeatedOpening = current.textOpening.map { opening in
                capturedOpenings.contains { similarOpening($0, opening) }
            } ?? false
            if repeatedOpening && difference < 0.045 {
                sawTurn = false
                sawPhysicalTurn = false
                contentChangeSince = nil
                waitingReason = .unchangedPage
                return .waitingForTurn
            }
            if difference >= 0.008, isGlobalToneChange(capturedFingerprint, current.fingerprint) {
                sawTurn = false
                sawPhysicalTurn = false
                contentChangeSince = nil
                waitingReason = .unchangedPage
                return .waitingForTurn
            }
            if difference > 0.085 { sawTurn = true }
            if difference < 0.008 && stableFrames >= 3 {
                sawTurn = false
                sawPhysicalTurn = false
            }
            // A fast page turn can occur entirely between analyzed frames. Require a
            // sustained, distributed change in print structure, not just elapsed time.
            // Affine exposure/contrast changes and a few shifted edges do not qualify.
            if movementReason == nil, difference >= 0.018,
               hasStructuralChange(capturedFingerprint, current.fingerprint) {
                if contentChangeSince == nil { contentChangeSince = current.timestamp }
            } else {
                contentChangeSince = nil
            }
            let sustainedContentChange = contentChangeSince.map {
                current.timestamp - $0 >= Self.contentChangeSettleTime && stableFrames >= 4
            } ?? false
            // Similar book layouts need less residual change after an observed page turn.
            // Without that evidence, small exposure/contrast shifts cannot release the gate.
            let requiredDifference = sawPhysicalTurn || sustainedContentChange ? 0.016 : 0.04
            if (!sawTurn && !sustainedContentChange) || difference < requiredDifference {
                waitingReason = .unchangedPage
                return .waitingForTurn
            }
        }

        guard autoEnabled else { waitingReason = .disabled; return .waitingForTurn }
        // Keep observing the page turn during the interval; resume automatically at its end.
        guard current.timestamp >= cooldownUntil else { waitingReason = .coolingDown; return .coolingDown }
        guard let stableSince,
              current.timestamp - stableSince >= (capturedFingerprint == nil
                ? Self.firstPageSettleTime : Self.nextPageSettleTime),
              stableFrames >= 3 else {
            waitingReason = movementReason ?? .stabilizing
            return .holdStill
        }

        pendingFingerprint = current.fingerprint
        pendingOpening = current.textOpening
        captureInProgress = true
        sawTurn = false
        sawPhysicalTurn = false
        contentChangeSince = nil
        waitingReason = .capturing
        return .captureNow
    }

    mutating func beginManualCapture(at timestamp: TimeInterval) -> Bool {
        guard !captureInProgress, timestamp.isFinite, timestamp >= cooldownUntil else { return false }
        captureInProgress = true
        pendingFingerprint = previous?.fingerprint
        pendingOpening = previous?.textOpening
        sawTurn = false
        sawPhysicalTurn = false
        contentChangeSince = nil
        return true
    }

    mutating func finishCapture(success: Bool, at timestamp: TimeInterval) {
        guard captureInProgress else { return }
        if success {
            cooldownUntil = timestamp + Self.minimumCaptureInterval
            if let pendingFingerprint { capturedFingerprint = pendingFingerprint }
            if let pendingOpening {
                capturedOpenings.append(pendingOpening)
                if capturedOpenings.count > 2 { capturedOpenings.removeFirst() }
            }
        }
        if let capturedFingerprint, let previous {
            sawTurn = sawTurn || fingerprintDistance(capturedFingerprint, previous.fingerprint) > 0.085
        }
        pendingFingerprint = nil
        pendingOpening = nil
        captureInProgress = false
        contentChangeSince = nil
        stableSince = previous?.timestamp
        stableFrames = previous == nil ? 0 : 1
    }

    private func maximumCornerMotion(_ lhs: [CGPoint], _ rhs: [CGPoint]) -> CGFloat {
        zip(lhs, rhs).map { a, b in hypot(a.x - b.x, a.y - b.y) }.max() ?? 1
    }

    /// Large automatic contrast changes can exceed the movement threshold as well.
    /// Reject an almost exact global gain/offset match before considering any turn path.
    private func isGlobalToneChange(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        let count = Double(lhs.count)
        let leftMean = lhs.reduce(0.0) { $0 + Double($1) } / count
        let rightMean = rhs.reduce(0.0) { $0 + Double($1) } / count
        var variance = 0.0, covariance = 0.0
        for index in lhs.indices {
            let left = Double(lhs[index]) - leftMean
            variance += left * left
            covariance += left * (Double(rhs[index]) - rightMean)
        }
        guard variance > count * 16 else { return false }
        let gain = covariance / variance
        guard (0.25...4).contains(gain) else { return false }
        let error = lhs.indices.reduce(0.0) { value, index in
            value + abs((Double(rhs[index]) - rightMean) - gain * (Double(lhs[index]) - leftMean))
        } / count
        return error < 1.5
    }

    /// Compare neighboring cells after compensating for a global contrast change.
    /// A localized shadow or illumination step changes too few edges to qualify.
    private func hasStructuralChange(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        let columns: Int
        switch lhs.count {
        case 768: columns = 24
        case 256: columns = 16
        default: return false
        }
        let count = Double(lhs.count)
        let leftMean = lhs.reduce(0.0) { $0 + Double($1) } / count
        let rightMean = rhs.reduce(0.0) { $0 + Double($1) } / count
        var leftVariance = 0.0, rightVariance = 0.0, covariance = 0.0
        for index in lhs.indices {
            let left = Double(lhs[index]) - leftMean
            let right = Double(rhs[index]) - rightMean
            leftVariance += left * left
            rightVariance += right * right
            covariance += left * right
        }
        guard leftVariance > count * 16, rightVariance > count * 16,
              covariance / sqrt(leftVariance * rightVariance) < 0.92 else { return false }
        let gain = min(2.0, max(0.2, covariance / leftVariance))
        var changedEdges = 0, totalEdges = 0
        func differs(_ first: Int, _ second: Int) -> Bool {
            let oldEdge = Double(lhs[second]) - Double(lhs[first])
            let newEdge = Double(rhs[second]) - Double(rhs[first])
            return abs(newEdge - gain * oldEdge) > 8
        }
        for index in lhs.indices {
            if index % columns + 1 < columns {
                totalEdges += 1
                if differs(index, index + 1) { changedEdges += 1 }
            }
            if index + columns < lhs.count {
                totalEdges += 1
                if differs(index, index + columns) { changedEdges += 1 }
            }
        }
        return Double(changedEdges) >= Double(totalEdges) * 0.24
    }

    static func pageArea(_ corners: [CGPoint]) -> CGFloat {
        guard corners.count == 4 else { return 0 }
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

    private func normalizedOpening(_ text: String?) -> String? {
        guard let text else { return nil }
        let scalars = text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let opening = String(String.UnicodeScalarView(scalars)).prefix(8)
        return opening.count >= 8 ? String(opening) : nil
    }

    private func similarOpening(_ lhs: String, _ rhs: String) -> Bool {
        let first = Array(lhs), second = Array(rhs)
        guard first.count == 8, second.count == 8 else { return false }
        return zip(first, second).filter { $0 != $1 }.count <= 1
    }
}
