package cn.juanye.pageflow.ocr

import cn.juanye.pageflow.model.NPoint
import cn.juanye.pageflow.model.NRect
import cn.juanye.pageflow.model.OCRPageAnalysis
import cn.juanye.pageflow.model.OCRTextLine
import cn.juanye.pageflow.model.medianD
import java.text.Normalizer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

internal fun charCount(s: String) = s.codePointCount(0, s.length)
internal fun String.cps(): List<Int> = codePoints().toArray().toList()
internal fun cpString(list: List<Int>): String = buildString { list.forEach { appendCodePoint(it) } }

private fun isAlnumCP(cp: Int): Boolean {
    val type = Character.getType(cp)
    return Character.isLetterOrDigit(cp) || type == Character.NON_SPACING_MARK.toInt() ||
        type == Character.COMBINING_SPACING_MARK.toInt() || type == Character.ENCLOSING_MARK.toInt() ||
        type == Character.LETTER_NUMBER.toInt() || type == Character.OTHER_NUMBER.toInt()
}

/** Port of OCRParagraphFormatter (OCRProcessing.swift). Boxes use bottom-left origin. */
object OCRParagraphFormatter {
    private data class Paragraph(var text: String, var end: NPoint)

    fun format(lines: List<OCRTextLine>, repeatedMarginalTexts: Set<String> = emptySet()): String =
        paragraphs(filtered(lines, repeatedMarginalTexts)).joinToString("\n\n") { it.text }

    fun layoutLines(lines: List<OCRTextLine>, repeatedMarginalTexts: Set<String> = emptySet(),
                    watermark: String? = null): List<OCRTextLine> =
        filtered(lines, repeatedMarginalTexts).mapNotNull { line ->
            val text = if (!watermark.isNullOrEmpty()) line.text.replace(watermark, "", ignoreCase = true) else line.text
            if (text.isBlank()) null else line.copy(text = text)
        }

    fun firstParagraphEnd(lines: List<OCRTextLine>): NPoint? = paragraphs(filtered(lines, emptySet())).firstOrNull()?.end

    fun rawText(lines: List<OCRTextLine>): String =
        readingBlocks(clean(lines)).flatMap { rows(it) }.joinToString("\n") { it.text }

    private fun clean(lines: List<OCRTextLine>): List<OCRTextLine> = lines.mapNotNull {
        val text = it.text.trim()
        if (text.isEmpty() || it.box.w <= 0 || it.box.h <= 0 || !it.box.x.isFinite() || !it.box.y.isFinite()) null
        else it.copy(text = text)
    }

    private fun filtered(lines: List<OCRTextLine>, repeated: Set<String>): List<OCRTextLine> {
        val all = clean(lines)
        return all.filter { line ->
            if (MarginalTextDetector.isPageNumber(line)) return@filter false
            if (MarginalTextDetector.isClearlyIsolatedMargin(line, all)) return@filter false
            !(repeated.contains(MarginalTextDetector.key(line.text)) && MarginalTextDetector.isCandidate(line, all))
        }
    }

    private fun paragraphs(lines: List<OCRTextLine>): List<Paragraph> = readingBlocks(lines).flatMap { block ->
        val ordered = rows(block)
        val first = ordered.firstOrNull() ?: return@flatMap emptyList<Paragraph>()
        val height = medianD(ordered.map { it.box.h })
        val leftEdges = ordered.map { it.box.minX }.sorted()
        val rightEdges = ordered.map { it.box.maxX }.sorted()
        val left = leftEdges[leftEdges.size / 5]
        val right = rightEdges[min(rightEdges.size - 1, rightEdges.size * 4 / 5)]
        val width = max(0.01, right - left)
        val indent = max(height * 0.8, width * 0.018)
        val shortLine = max(height * 2.2, width * 0.14)
        val pitches = ordered.zipWithNext { a, b -> a.box.midY - b.box.midY }.filter { it > height * 0.6 && it < height * 3 }
        val pitch = if (pitches.isEmpty()) height * 1.4 else medianD(pitches)
        val result = mutableListOf<Paragraph>()
        var paragraph = Paragraph(first.text, NPoint(first.box.maxX, first.box.midY))
        for ((previous, current) in ordered.zipWithNext()) {
            val largeGap = previous.box.midY - current.box.midY > max(pitch * 1.5, height * 1.8)
            val indented = current.box.minX - left > indent
            val previousShort = right - previous.box.maxX > shortLine
            val returnsToMargin = current.box.minX - left <= indent
            if (largeGap || indented || (previousShort && returnsToMargin)) {
                result.add(paragraph.copy())
                paragraph.text = current.text
            } else {
                paragraph.text += separator(paragraph.text, current.text) + current.text
            }
            paragraph.end = NPoint(current.box.maxX, current.box.midY)
        }
        result.add(paragraph)
        result
    }

    /** Find a vertical whitespace gutter before grouping rows (two-column pages / unsplit spreads). */
    private fun readingBlocks(lines: List<OCRTextLine>, depth: Int = 0): List<List<OCRTextLine>> {
        if (lines.size < 6 || depth >= 3) return if (lines.isEmpty()) emptyList() else listOf(lines)
        val height = medianD(lines.map { it.box.h })
        var bestDivider: Double? = null
        var bestScore = 0.0
        for (step in 25..75) {
            val divider = step / 100.0
            val left = lines.filter { it.box.maxX <= divider }
            val right = lines.filter { it.box.minX >= divider }
            val spanning = lines.size - left.size - right.size
            if (left.size < 3 || right.size < 3 || spanning > max(1, lines.size / 8)) continue
            val gap = (right.minOfOrNull { it.box.minX } ?: divider) - (left.maxOfOrNull { it.box.maxX } ?: divider)
            if (gap < max(0.025, height * 0.8) || medianD(left.map { it.box.w }) < 0.14 ||
                medianD(right.map { it.box.w }) < 0.14) continue
            val overlap = min(left.maxOf { it.box.maxY }, right.maxOf { it.box.maxY }) -
                max(left.minOf { it.box.minY }, right.minOf { it.box.minY })
            if (overlap < height * 2.5) continue
            val score = gap * min(left.size, right.size) - spanning * 0.02
            if (bestDivider == null || score > bestScore) { bestDivider = divider; bestScore = score }
        }
        val divider = bestDivider ?: return listOf(lines)
        val spanning = rows(lines.filter { it.box.minX < divider && it.box.maxX > divider })
        val columnLines = lines.filter { it.box.maxX <= divider || it.box.minX >= divider }
        val blocks = mutableListOf<List<OCRTextLine>>()
        var ceiling = Double.POSITIVE_INFINITY
        for (span in spanning) {
            val band = columnLines.filter { it.box.midY < ceiling && it.box.midY > span.box.midY }
            for (column in listOf(band.filter { it.box.maxX <= divider }, band.filter { it.box.minX >= divider })) {
                blocks += readingBlocks(column, depth + 1)
            }
            blocks.add(listOf(span))
            ceiling = span.box.midY
        }
        val remaining = columnLines.filter { it.box.midY < ceiling }
        for (column in listOf(remaining.filter { it.box.maxX <= divider }, remaining.filter { it.box.minX >= divider })) {
            blocks += readingBlocks(column, depth + 1)
        }
        return blocks
    }

    private fun rows(lines: List<OCRTextLine>): List<OCRTextLine> {
        val ordered = lines.sortedWith { a, b ->
            if (a.box.midY == b.box.midY) a.box.minX.compareTo(b.box.minX) else b.box.midY.compareTo(a.box.midY)
        }
        val groups = mutableListOf<MutableList<OCRTextLine>>()
        for (line in ordered) {
            val anchor = groups.lastOrNull()?.firstOrNull()
            if (anchor != null && abs(anchor.box.midY - line.box.midY) <= min(anchor.box.h, line.box.h) * 0.48) {
                groups.last().add(line)
            } else groups.add(mutableListOf(line))
        }
        return groups.map { fragments ->
            val sorted = fragments.sortedBy { it.box.minX }
            var text = ""
            var bounds = NRect.NULL
            for (f in sorted) {
                if (text.isNotEmpty()) text += separator(text, f.text)
                text += f.text
                bounds = bounds.union(f.box)
            }
            OCRTextLine(text, bounds, sorted.minOfOrNull { it.confidence } ?: 0f)
        }
    }

    fun separator(previous: String, next: String): String {
        if (previous.isEmpty() || next.isEmpty()) return ""
        val last = previous.codePointBefore(previous.length)
        val first = next.codePointAt(0)
        if (last == '-'.code || last == 0x00AD || isCJK(last) || isCJK(first)) return ""
        if (",.;:!?)]}".contains(first.toChar())) return ""
        return " "
    }

    fun isCJK(v: Int): Boolean = v in 0x3000..0x30FF || v in 0x3400..0x9FFF || v in 0xF900..0xFAFF ||
        v in 0xFF00..0xFFEF || v in 0x20000..0x2FA1F
}

object MarginalTextDetector {
    private val footnoteRegex = Regex("""^(?:[\*†‡①②③④⑤⑥⑦⑧⑨⑩]|\d+[.、)）]|注|註|按[:：]|编者|編者|译者|譯者|Note\b|Source\b)""", RegexOption.IGNORE_CASE)
    private val pageNumberRegex = Regex("""^(?:[-—–·•]\s*)?(?:(?:第\s*)?\d{1,4}(?:\s*页)?|[ivxlcdmIVXLCDM]{1,7})(?:\s*[-—–·•])?$""")
    private val keyRegex = Regex("""[\s\p{P}\d]+""")

    fun isClearlyIsolatedMargin(line: OCRTextLine, lines: List<OCRTextLine>): Boolean {
        if (!(line.box.midY < 0.10 || line.box.midY > 0.94) || line.box.w > 0.55 || charCount(line.text) > 40) return false
        val body = lines.filter { it.box.midY >= 0.16 && it.box.midY <= 0.87 && it.box.w >= 0.25 }
        if (body.size < 6) return false
        val height = medianD(body.map { it.box.h })
        if (line.box.h > height * 0.72 || (body.minOfOrNull { abs(it.box.midY - line.box.midY) } ?: 0.0) < height * 3.5) return false
        return !isFootnote(line, lines, height)
    }

    private fun isFootnote(line: OCRTextLine, lines: List<OCRTextLine>, bodyHeight: Double): Boolean {
        val text = line.text.trim()
        if (footnoteRegex.containsMatchIn(text)) return true
        val nearby = lines.filter {
            it != line && !isPageNumber(it) && it.box.h <= bodyHeight * 0.85 &&
                abs(it.box.midY - line.box.midY) <= max(line.box.h, it.box.h) * 2.6
        }
        return nearby.isNotEmpty()
    }

    fun repeatedTexts(analyses: List<OCRPageAnalysis>): Set<String> {
        val counts = HashMap<String, Int>()
        for (analysis in analyses) {
            val candidates = analysis.lines.filter { isCandidate(it, analysis.lines) }.map { key(it.text) }.filter { it.isNotEmpty() }.toSet()
            for (c in candidates) counts[c] = (counts[c] ?: 0) + 1
        }
        return counts.filter { it.value >= 2 }.keys
    }

    fun key(text: String): String = text.lowercase().replace(keyRegex, "")

    fun isPageNumber(line: OCRTextLine): Boolean {
        val bottom = line.box.midY < 0.13
        val top = line.box.midY > 0.93
        if (!(bottom || top) || line.box.w >= 0.18) return false
        return pageNumberRegex.matches(line.text.trim())
    }

    fun isCandidate(line: OCRTextLine, lines: List<OCRTextLine>): Boolean {
        if (!(line.box.midY < 0.16 || line.box.midY > 0.87) || charCount(line.text) > 70) return false
        val body = lines.filter { it.box.midY >= 0.16 && it.box.midY <= 0.87 }
        if (body.size < 3) return false
        val bodyHeight = medianD(body.map { it.box.h })
        if (line.box.h > bodyHeight * 1.08) return false
        if (isFootnote(line, lines, bodyHeight)) return false
        val nearest = body.minOfOrNull { abs(it.box.midY - line.box.midY) } ?: 0.0
        return line.box.h <= bodyHeight * 0.86 || nearest >= bodyHeight * 2.8
    }
}

object PageDuplicateDetector {
    private val numberRegex = Regex("""[-+−]?\d+(?:[.,，．:/]\d+)*[%％]?""")

    fun openingPrefix(text: String, count: Int = 8): String = cpString(normalized(text).cps().take(max(0, count)))

    fun isRecentDuplicate(current: OCRPageAnalysis, previous: OCRPageAnalysis): Boolean {
        val currentText = normalized(current.text)
        val previousText = normalized(previous.text)
        val co = openingPrefix(current.text)
        val po = openingPrefix(previous.text)
        if (charCount(co) != 8 || charCount(po) != 8 || similarity(co, po) < 0.75 ||
            numericTokens(current.text) != numericTokens(previous.text)) return false
        val cc = charCount(currentText); val pc = charCount(previousText)
        if (min(cc, pc) < 24) return false
        val lengthRatio = min(cc, pc).toDouble() / max(1, max(cc, pc))
        val sim = similarity(currentText, previousText)
        val sameText = lengthRatio >= 0.55 && sim >= 0.80
        val sameVisual = lengthRatio >= 0.85 && sim >= 0.60 && visualMatch(current.visualFingerprint, previous.visualFingerprint)
        return sameText || sameVisual
    }

    fun isDuplicate(current: OCRPageAnalysis, previous: OCRPageAnalysis): Boolean {
        val currentText = normalized(current.text)
        val previousText = normalized(previous.text)
        val cc = charCount(currentText); val pc = charCount(previousText)
        if (min(cc, pc) < 100 || min(current.lines.size, previous.lines.size) < 4) return false
        if (numericTokens(current.text) != numericTokens(previous.text)) return false
        val ratio = min(cc, pc).toDouble() / max(cc, pc)
        if (ratio < 0.90 || similarity(currentText, previousText) < 0.94 || !hasSmallOrderedDifference(currentText, previousText)) return false
        val sameOpening = similarity(cpString(currentText.cps().take(36)), cpString(previousText.cps().take(36))) >= 0.94
        val cp = normalized(current.text.split("\n\n").firstOrNull() ?: "")
        val pp = normalized(previous.text.split("\n\n").firstOrNull() ?: "")
        val sameEnding = min(charCount(cp), charCount(pp)) >= 24 &&
            similarity(cpString(cp.cps().takeLast(24)), cpString(pp.cps().takeLast(24))) >= 0.90
        val f = current.firstParagraphEnd; val s = previous.firstParagraphEnd
        val sameLayout = f != null && s != null && abs(f.x - s.x) <= 0.045 && abs(f.y - s.y) <= 0.04
        val sameVisual = visualMatch(current.visualFingerprint, previous.visualFingerprint)
        return listOf(sameOpening, sameEnding && sameLayout, sameVisual).count { it } >= 2
    }

    private fun normalized(text: String): String = cpString(text.lowercase().cps().filter { isAlnumCP(it) })

    fun numericTokens(text: String): List<String> {
        val folded = Normalizer.normalize(text, Normalizer.Form.NFKC)
        return numberRegex.findAll(folded).map { it.value }.toList()
    }

    private fun hasSmallOrderedDifference(left: String, right: String): Boolean {
        if (left == right) return true
        val first = left.cps(); val second = right.cps()
        val budget = max(1, min(24, (max(first.size, second.size) * 0.015).toInt()))
        if (abs(first.size - second.size) > budget) return false
        val inf = budget + 1
        var previous = IntArray(second.size + 1) { inf }
        var current = previous.copyOf()
        for (c in 0..min(second.size, budget)) previous[c] = c
        for (row in 1..first.size) {
            val lower = max(1, row - budget)
            val upper = min(second.size, row + budget)
            if (lower > upper) return false
            current[0] = min(row, inf)
            if (lower > 1) current[lower - 1] = inf
            if (upper < second.size) current[upper + 1] = inf
            var minimum = inf
            for (column in lower..upper) {
                val replacement = previous[column - 1] + if (first[row - 1] == second[column - 1]) 0 else 1
                current[column] = min(min(previous[column] + 1, current[column - 1] + 1), replacement)
                minimum = min(minimum, current[column])
            }
            if (minimum > budget) return false
            val t = previous; previous = current; current = t
        }
        return previous[second.size] <= budget
    }

    private fun similarity(left: String, right: String): Double {
        if (left == right) return if (left.isEmpty()) 0.0 else 1.0
        val a = shingles(left); val b = shingles(right)
        if (a.isEmpty() || b.isEmpty()) return 0.0
        return 2.0 * a.intersect(b).size / (a.size + b.size)
    }

    private fun shingles(text: String): Set<String> {
        val c = text.cps()
        if (c.size < 3) return setOf(text)
        return (0..c.size - 3).map { cpString(c.subList(it, it + 3)) }.toSet()
    }

    private fun visualMatch(first: List<Int>, second: List<Int>): Boolean {
        if (first.size != second.size || first.size < 256) return false
        val fm = first.average(); val sm = second.average()
        val contrast = first.sumOf { abs(it - fm) } / first.size
        if (contrast < 5) return false
        val diff = first.indices.sumOf { abs((first[it] - fm) - (second[it] - sm)) } / first.size
        return diff <= 7.5
    }
}
