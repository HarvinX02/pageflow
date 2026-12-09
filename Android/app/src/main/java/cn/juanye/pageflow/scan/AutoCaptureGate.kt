package cn.juanye.pageflow.scan

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.sqrt

/** Normalized point used by the live scanner (top-left origin, portrait preview frame). */
data class P2(val x: Double, val y: Double)

/**
 * Port of AutoCaptureGate.swift. Runs on the analysis thread; timestamps come from one
 * monotonic clock (seconds).
 */
class AutoCaptureGate {
    companion object {
        const val MINIMUM_CAPTURE_INTERVAL = 1.5
        const val MINIMUM_PAGE_AREA = 0.12
        private const val FIRST_PAGE_SETTLE = 0.28
        private const val NEXT_PAGE_SETTLE = 0.48
        private const val CONTENT_CHANGE_SETTLE = 0.90

        fun pageArea(c: List<P2>): Double {
            if (c.size != 4) return 0.0
            var doubled = 0.0
            for (i in 0 until 4) { val a = c[i]; val b = c[(i + 1) % 4]; doubled += a.x * b.y - b.x * a.y }
            return abs(doubled) / 2
        }

        fun fingerprintDistance(l: IntArray, r: IntArray): Double {
            if (l.size != r.size || l.isEmpty()) return 1.0
            val lm = l.average(); val rm = r.average()
            var total = 0.0
            for (i in l.indices) total += abs((l[i] - lm) - (r[i] - rm))
            return total / (l.size * 255.0)
        }
    }

    class Observation(
        val timestamp: Double,
        /** Ordered top-left, top-right, bottom-right, bottom-left (physical upright). */
        val corners: List<P2>,
        val fingerprint: IntArray,
        var textOpening: String? = null,
        var cameraIsFocusing: Boolean = false,
    )

    enum class Outcome { searching, holdStill, waitingForTurn, capturing, captureNow, coolingDown }
    enum class WaitingReason { noPage, pageTooSmall, cornersMoving, contentsMoving, focusing, stabilizing, unchangedPage, disabled, coolingDown, capturing }

    var waitingReason = WaitingReason.noPage; private set

    private class Sample(val timestamp: Double, val corners: List<P2>, val fingerprint: IntArray, val textOpening: String?)

    private var previous: Sample? = null
    private var stableSince: Double? = null
    private var stableFrames = 0
    private var missingFrames = 0
    private var capturedFingerprint: IntArray? = null
    private val capturedOpenings = ArrayList<String>()
    private var pendingFingerprint: IntArray? = null
    private var pendingOpening: String? = null
    private var sawTurn = false
    private var sawPhysicalTurn = false
    private var contentChangeSince: Double? = null
    private var captureInProgress = false
    private var cooldownUntil = Double.NEGATIVE_INFINITY

    fun reset(preservingCooldown: Boolean = true) {
        val deadline = cooldownUntil
        previous = null; stableSince = null; stableFrames = 0; missingFrames = 0
        capturedFingerprint = null; capturedOpenings.clear(); pendingFingerprint = null; pendingOpening = null
        sawTurn = false; sawPhysicalTurn = false; contentChangeSince = null; captureInProgress = false
        cooldownUntil = if (preservingCooldown) deadline else Double.NEGATIVE_INFINITY
        waitingReason = WaitingReason.noPage
    }

    fun pause() {
        previous = null; stableSince = null; stableFrames = 0; missingFrames = 0
        sawTurn = false; sawPhysicalTurn = false; contentChangeSince = null
    }

    fun observe(observation: Observation?, autoEnabled: Boolean): Outcome {
        if (observation == null || observation.corners.size != 4 || observation.fingerprint.isEmpty() ||
            pageArea(observation.corners) < MINIMUM_PAGE_AREA) {
            waitingReason = if (observation != null && observation.corners.size == 4 && observation.fingerprint.isNotEmpty())
                WaitingReason.pageTooSmall else WaitingReason.noPage
            missingFrames += 1
            contentChangeSince = null
            if (missingFrames >= 2) {
                previous = null; stableSince = null; stableFrames = 0
                if (capturedFingerprint != null) { sawTurn = true; sawPhysicalTurn = true }
            }
            return if (captureInProgress) Outcome.capturing else Outcome.searching
        }

        missingFrames = 0
        val current = Sample(observation.timestamp, observation.corners, observation.fingerprint, normalizedOpening(observation.textOpening))

        var movementReason: WaitingReason? = null
        val prev = previous
        if (prev != null) {
            val cornerMotion = maximumCornerMotion(prev.corners, current.corners)
            val imageMotion = fingerprintDistance(prev.fingerprint, current.fingerprint)
            if (cornerMotion > 0.03 || imageMotion > 0.075 || current.timestamp < prev.timestamp) {
                movementReason = if (cornerMotion > 0.03) WaitingReason.cornersMoving else WaitingReason.contentsMoving
                if (observation.cameraIsFocusing) movementReason = WaitingReason.focusing
                stableSince = current.timestamp
                stableFrames = 1
                contentChangeSince = null
                if (capturedFingerprint != null && (cornerMotion > 0.045 || imageMotion > 0.095)) sawTurn = true
                if (capturedFingerprint != null && (cornerMotion > 0.07 || imageMotion > 0.15)) sawPhysicalTurn = true
            } else stableFrames += 1
        } else {
            stableSince = current.timestamp
            stableFrames = 1
        }
        previous = current

        if (captureInProgress) { waitingReason = WaitingReason.capturing; return Outcome.capturing }

        val captured = capturedFingerprint
        if (captured != null) {
            val difference = fingerprintDistance(captured, current.fingerprint)
            val repeatedOpening = current.textOpening?.let { o -> capturedOpenings.any { similarOpening(it, o) } } ?: false
            if (repeatedOpening && difference < 0.045) {
                sawTurn = false; sawPhysicalTurn = false; contentChangeSince = null
                waitingReason = WaitingReason.unchangedPage
                return Outcome.waitingForTurn
            }
            if (difference >= 0.008 && isGlobalToneChange(captured, current.fingerprint)) {
                sawTurn = false; sawPhysicalTurn = false; contentChangeSince = null
                waitingReason = WaitingReason.unchangedPage
                return Outcome.waitingForTurn
            }
            if (difference > 0.085) sawTurn = true
            if (difference < 0.008 && stableFrames >= 3) { sawTurn = false; sawPhysicalTurn = false }
            if (movementReason == null && difference >= 0.018 && hasStructuralChange(captured, current.fingerprint)) {
                if (contentChangeSince == null) contentChangeSince = current.timestamp
            } else contentChangeSince = null
            val sustained = contentChangeSince?.let { current.timestamp - it >= CONTENT_CHANGE_SETTLE && stableFrames >= 4 } ?: false
            val required = if (sawPhysicalTurn || sustained) 0.016 else 0.04
            if ((!sawTurn && !sustained) || difference < required) {
                waitingReason = WaitingReason.unchangedPage
                return Outcome.waitingForTurn
            }
        }

        if (!autoEnabled) { waitingReason = WaitingReason.disabled; return Outcome.waitingForTurn }
        if (current.timestamp < cooldownUntil) { waitingReason = WaitingReason.coolingDown; return Outcome.coolingDown }
        val since = stableSince
        val settle = if (capturedFingerprint == null) FIRST_PAGE_SETTLE else NEXT_PAGE_SETTLE
        if (since == null || current.timestamp - since < settle || stableFrames < 3) {
            waitingReason = movementReason ?: WaitingReason.stabilizing
            return Outcome.holdStill
        }
        pendingFingerprint = current.fingerprint
        pendingOpening = current.textOpening
        captureInProgress = true
        sawTurn = false; sawPhysicalTurn = false; contentChangeSince = null
        waitingReason = WaitingReason.capturing
        return Outcome.captureNow
    }

    fun beginManualCapture(timestamp: Double): Boolean {
        if (captureInProgress || !timestamp.isFinite() || timestamp < cooldownUntil) return false
        captureInProgress = true
        pendingFingerprint = previous?.fingerprint
        pendingOpening = previous?.textOpening
        sawTurn = false; sawPhysicalTurn = false; contentChangeSince = null
        return true
    }

    fun finishCapture(success: Boolean, timestamp: Double) {
        if (!captureInProgress) return
        if (success) {
            cooldownUntil = timestamp + MINIMUM_CAPTURE_INTERVAL
            pendingFingerprint?.let { capturedFingerprint = it }
            pendingOpening?.let {
                capturedOpenings.add(it)
                if (capturedOpenings.size > 2) capturedOpenings.removeAt(0)
            }
        }
        val captured = capturedFingerprint; val prev = previous
        if (captured != null && prev != null) sawTurn = sawTurn || fingerprintDistance(captured, prev.fingerprint) > 0.085
        pendingFingerprint = null; pendingOpening = null
        captureInProgress = false
        contentChangeSince = null
        stableSince = prev?.timestamp
        stableFrames = if (prev == null) 0 else 1
    }

    private fun maximumCornerMotion(l: List<P2>, r: List<P2>): Double =
        l.zip(r).maxOfOrNull { (a, b) -> hypot(a.x - b.x, a.y - b.y) } ?: 1.0

    private fun isGlobalToneChange(l: IntArray, r: IntArray): Boolean {
        if (l.size != r.size || l.isEmpty()) return false
        val n = l.size.toDouble()
        val lm = l.average(); val rm = r.average()
        var variance = 0.0; var covariance = 0.0
        for (i in l.indices) { val a = l[i] - lm; variance += a * a; covariance += a * (r[i] - rm) }
        if (variance <= n * 16) return false
        val gain = covariance / variance
        if (gain < 0.25 || gain > 4) return false
        var error = 0.0
        for (i in l.indices) error += abs((r[i] - rm) - gain * (l[i] - lm))
        return error / n < 1.5
    }

    private fun hasStructuralChange(l: IntArray, r: IntArray): Boolean {
        if (l.size != r.size) return false
        val columns = when (l.size) { 768 -> 24; 256 -> 16; else -> return false }
        val n = l.size.toDouble()
        val lm = l.average(); val rm = r.average()
        var lv = 0.0; var rv = 0.0; var cov = 0.0
        for (i in l.indices) { val a = l[i] - lm; val b = r[i] - rm; lv += a * a; rv += b * b; cov += a * b }
        if (lv <= n * 16 || rv <= n * 16 || cov / sqrt(lv * rv) >= 0.92) return false
        val gain = (cov / lv).coerceIn(0.2, 2.0)
        var changed = 0; var total = 0
        fun differs(f: Int, s: Int): Boolean = abs((r[s] - r[f]) - gain * (l[s] - l[f])) > 8
        for (i in l.indices) {
            if (i % columns + 1 < columns) { total++; if (differs(i, i + 1)) changed++ }
            if (i + columns < l.size) { total++; if (differs(i, i + columns)) changed++ }
        }
        return changed >= total * 0.24
    }

    private fun normalizedOpening(text: String?): String? {
        if (text == null) return null
        val sb = StringBuilder()
        var count = 0
        for (cp in text.codePoints().toArray()) {
            if (Character.isLetterOrDigit(cp)) { sb.appendCodePoint(cp); count++; if (count == 8) break }
        }
        return if (count >= 8) sb.toString() else null
    }

    private fun similarOpening(l: String, r: String): Boolean {
        val a = l.codePoints().toArray(); val b = r.codePoints().toArray()
        if (a.size != 8 || b.size != 8) return false
        return a.indices.count { a[it] != b[it] } <= 1
    }
}
