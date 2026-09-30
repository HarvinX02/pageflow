# PageFlow

<p>
  <a href="./README.md"><img alt="中文" src="https://img.shields.io/badge/中文-阅读中文文档-5c6570?style=for-the-badge"></a>
  <a href="./README.en.md"><img alt="English" src="https://img.shields.io/badge/English-Current%20document-1677ff?style=for-the-badge"></a>
</p>

An iPhone client for continuous book-page and document scanning. Choose single-page or two-page-spread mode, tap **Start scanning**, and the rear camera continuously analyzes the scene. It captures a high-quality image when a page is stable, then continues after a new page is turned without requiring a shutter tap per page.

PageFlow supports iOS 17+, single pages and spreads, portrait and landscape scanning, continuous page turns, OCR paragraph reconstruction, header/footer filtering, watermark-text filtering, recoverable page/job deletion, text and image PDF previews, separate images, stitched images, and TXT export. It uses SwiftUI and Apple frameworks without third-party iOS dependencies. Capture, OCR, and duplicate decisions run on-device.

## Current work: five capture and export improvements

This change is being submitted for cloud validation. The last validated release is `0.1.0 (11)`; its test result does not validate this new code.

| Requirement | Implementation and principle | Limits |
| --- | --- | --- |
| Faster scanning | Readable upright images run one accurate OCR pass. Capture uses inexpensive text geometry and only probes alternative orientation when needed. A strong observed page turn permits a smaller final image difference. | The minimum one-second interval remains. Physical-device latency is not yet measured. |
| Crop exactly to the green outline | Freeze preview corners, map video/photo field of view, then perspective-crop that same quadrilateral. Storage never performs a second outer crop. | Page movement between the video frame and photo can still shift content. |
| Better recognition | Only uncertain lines receive a mildly enhanced second pass. Replacement requires overlap, confidence gain, comparable length, and unchanged digits. Keep alternatives for review. | Not error-free; conflicting amounts are never silently replaced. |
| Centered single leaf | Prefer a rectangle containing the view center. A consistent dark spine in a full-book rectangle selects only the center-side leaf. | Do not guess when centered on the spine; retain ordinary landscape paper when no reliable spine exists. |
| Original-format text output | `LayoutTextExporter` draws selectable text at OCR coordinates. TXT retains physical rows, estimated indentation/blank lines and form-feed page separators. | Text PDF contains no scan bitmap; exact fonts and table rules are not reconstructed. A monospaced TXT viewer is recommended. |

Manually edited text uses the current text and explicit line breaks on its corresponding PDF page. Old OCR coordinates cannot safely represent edited content and never overwrite it. Original-layout text PDF, scan-image PDF, individual images and stitched images remain separate outputs.

## Workflow

1. Open the app, allow camera access, and select **Single page** or **Two-page spread**.
2. Tap **Start scanning**. The app automatically captures a high-resolution page when it is stable.
3. After capture, the status becomes “Scanned, turn page to continue.” A stable new page is scanned automatically; the app **does not pause itself**.
4. Tap **Pause scanning** only when you want to stop automatic capture. Preview remains active; tap Start to resume.
5. Use **Manual capture** for missed pages, weak page edges, or failed outline detection.
6. Open **Pages** to inspect thumbnails, reorder pages, edit OCR text, and delete several pages at once.
7. Tap **Finish** and choose text PDF (A4/A5), scan-image PDF, stitched images, or individual images. Preview before sharing. TXT can be exported directly. Image outputs wait for photo storage but do not require successful OCR.
8. Open **Recycle Bin** from Scan Jobs or the Pages menu. Inspect the reason, image, and text; select multiple items to restore or confirm permanent deletion.
9. For existing documents, use **Reprocess OCR** in Pages to apply the new ordering and marginal-text rules. Bulk processing preserves manually edited text; confirmed single-page recognition can replace an edit.

## September 30, 2026 iteration

This iteration addresses sideways/spread OCR ordering, headers and footers inside body text, repeated capture, image exports, and recovery. Every successful photo starts a **one-second minimum interval**. Page-turn observations continue during that interval and automatic capture resumes without another Start tap.

[GitHub Actions build 11](https://github.com/HarvinX02/pageflow-ios/actions/runs/36696664484) passed Xcode compilation, all 46 simulator tests (zero failures), signed archiving, IPA export, and TestFlight upload. The validated code commit is `e44811c`; the uploaded version is `0.1.0 (11)`, available for updating after Apple finishes processing. Real books, hand occlusion, and lighting still require physical-device validation.

Cloud compilation exposed an oversized SwiftUI expression in the page list. The list, rows, toolbar, confirmations, and alerts have been separated into views to reduce type-inference complexity while preserving behavior.

## Features, implementation, and principles

### Live camera and continuous capture

| Feature | Implementation | Reason |
| --- | --- | --- |
| Live preview and high-resolution capture | One `AVCaptureSession` configures `AVCaptureVideoDataOutput` and `AVCapturePhotoOutput`. Video frames make rapid decisions; photo output saves the final page. | Preview analysis does not require saving every frame, while final scans keep high resolution. |
| Isolated work queues | Camera setup, Vision analysis, and image processing run on separate queues. MainActor updates state and commits the index in order. | Expensive recognition stays in the background; persisted changes follow the same order as editing and restoration. |
| Analysis throttling | At most one video frame is analyzed every `0.10` seconds; late frames are discarded. | During fast turns, the system evaluates the newest scene rather than stale queued frames. |
| Focus and exposure | Continuous autofocus and autoexposure are enabled, with balanced photo quality. | Balances readable text against unnecessary capture delay. |
| Storage backpressure | New automatic photo requests pause when pending saves reach a threshold. | Prevents capture from exceeding storage, thumbnail, and OCR capacity. |

The core code is [CameraScanner.swift](PageFlow/CameraScanner.swift). `CameraScanner` bridges camera-pipeline state to SwiftUI messages such as “Place the page,” “Hold still,” and “Scanned, turn page to continue.”

### Page detection, stability, and page turns

```text
live video frame
  -> Vision page outline / text-region fallback
  -> grayscale page fingerprint
  -> AutoCaptureGate stability and page-change decision
  -> high-resolution photo request
  -> perspective correction, spread confirmation, and split
  -> local persistence, OCR, and text formatting
  -> wait for a different page, then continue automatically
```

- **Page outline**: `VNDetectRectanglesRequest` looks for four page corners. Single-page mode keeps at most one candidate; spread mode evaluates several candidates for adjacent, similar-sized pages.
- **Text fallback**: when rectangles are repeatedly missing, a lower-frequency fast `VNRecognizeTextRequest` looks for sufficient text coverage. It temporarily uses the full frame as a candidate, helping pages whose edges are weak.
- **Stability gate**: [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) compares corner movement and a low-resolution grayscale fingerprint. The first page needs about `0.28` seconds of stability; a later page needs about `0.36` seconds before a photo request.
- **Duplicate prevention**: after capture, the state machine stores the page fingerprint and waits for a turn. Matching content is not captured again; only substantially different content starts a new stability window.
- **Start and Pause**: Start enables continuous automatic capture. Pause disables only automatic capture. A successful scan never pauses the app by itself.
- **One-second interval**: the successful photo-processing callback sets `cooldownUntil = systemUptime + 1.0`. Automatic and manual capture both check that deadline. Pause, mode changes, and session resets retain it. Video observations and photo callbacks use one monotonic clock. Stability/turn evidence keeps updating during the interval; failed photos do not start a success interval.
- **Two-stage duplicate handling**: a live fingerprint avoids repeatedly triggering on the same scene. After storage, complete OCR, paragraph geometry, and image fingerprints review acquired pages. Video frames that never trigger a photo do not create files or recycle-bin items.

These values are decision thresholds, not end-to-end scan-time guarantees. Focusing, photo capture, perspective processing, disk writes, and OCR all contribute to perceived latency. Any speed change must also be measured against missed pages, duplicate pages, and blur.

### Portrait, landscape, and spreads

Portrait, upside-down portrait, and both landscape orientations are supported. A shared orientation mapping updates preview, Vision analysis, green-outline coordinates, and photo rotation together. After a device rotation the current scene must become stable again, while the last captured-page fingerprint is retained so rotating the phone does not duplicate a page.

Landscape is recommended for spreads so both leaves and outer edges fit in frame. In landscape, the lower status area, thumbnails, and control area are hidden to maximize camera height. The top toolbar keeps mode selection and Start/Pause; **More** (`…`) contains Manual capture and Finish.

### Previous perspective correction and spread splitting (superseded by the outline rules above)

Spread captures retain the full frame until [PageImageProcessor.swift](PageFlow/PageImageProcessor.swift) handles text orientation and splitting. Previously the full-frame fallback could send an unsplit book to single-page OCR. Orientation now precedes leaf selection so one side is not cropped too early.

`TextRecognition.uprightImage` normalizes UIImage metadata, then probes text at a maximum side length of 1100 pixels. At least five horizontal lines and mean confidence ≥0.78 accept the current direction. Otherwise 90°, 180°, and 270° are compared; rotation requires at least three horizontal lines, confidence ≥0.55, and a score both 1.5 times the initial score and 25 points higher. Uncertain evidence preserves the current direction.

Vision searches up to eight rectangles at confidence ≥0.65. A pair needs aligned, similarly sized, horizontally separate leaves; both `CIPerspectiveCorrection` crops must succeed. Otherwise the processor tries a whole-spread rectangle. A source aspect ratio >1.12 permits splitting using a dark central gutter or the midpoint. Disjoint integer regions cover every column, including odd widths. Each leaf then attempts an outer-background crop; uncertain edges retain the available image. Narrow images are not forcibly halved.

Curved gutters, glare, shadows, fingers, and incomplete page framing still affect results. An overhead stand, even light, and complete visible page edges substantially improve reliability.

### Local data, OCR, and paragraphs

[ScanLibrary.swift](PageFlow/ScanLibrary.swift) stores processed scan JPEGs, thumbnails, and `library.json` in Application Support. Image preparation is serial background work. MainActor commits atomic index snapshots in mutation order, preventing older background snapshots from overwriting an edit or restore. Capture recovery manifests cover interruptions between image writes and index commits. Content remains local; exports use the iOS share sheet.

Final recognition in [OCRProcessing.swift](PageFlow/OCRProcessing.swift) uses accurate Vision OCR with Simplified Chinese, Traditional Chinese, and English when supported by the OS. It retains line text, coordinates, confidence, raw OCR, formatted text, and a 32×32 grayscale fingerprint. Request tokens prevent late results from overwriting newer recognition or manual edits.

Ordering first compensates small tilt using the median text-baseline slope. Vertical whitespace divides leaves/columns, which read all of the left column before the right column. Spanning headings divide horizontal bands. Fragments within a height tolerance join left to right into rows; indentation, spacing, and short preceding rows infer paragraph boundaries. Chinese lines join directly and English receives spaces. Tables, equations, vertical text, and complex magazine layouts still need review; this is not a complete document-layout model.

### Headers, footers, and false-removal protection

Vision coordinates originate at the lower-left corner. Independent page numbers are removed only near the top/bottom and with normalized width <0.18. Other marginal text requires more evidence:

| Case | Evidence | Protection |
| --- | --- | --- |
| Repeated header/footer | y<0.16 or y>0.87, ≤70 characters, small or separated from the body, and normalized text present on at least two pages. | Matching words within body text remain. Large headings and ordinary body rows are retained. |
| Unique isolated label | y<0.10 or y>0.94, ≤40 characters, width≤0.55, at least six body lines, font height≤0.72 of body median, and separation≥3.5 body-line heights. | Footnote markers and adjacent small-text blocks prevent removal. |
| Original evidence | `analysis.rawText`, line coordinates, and the scan image are retained. | Compare the image and correct text when a rule misclassifies unusual material. |

Each completed OCR result refreshes repeated marginal text for the current document and reformats pages without manual edits. Old versions lack line coordinates and need explicit reprocessing. Text outside an image already cropped by an older version cannot be reconstructed by OCR.

### Complete-page duplicate and occlusion review

A new page is compared with up to six preceding page analyses. Both need at least 100 normalized body characters and four lines; length ratio must be ≥0.90, trigram Dice similarity ≥0.94, and ordered edit difference ≤1.5% with a maximum of 24 edits. Different Arabic-number sequences veto automatic exclusion, protecting changed amounts or identifiers in otherwise identical forms. Full-width digits are normalized; filtered page numbers do not participate.

After those body checks, at least two of three supporting signals must match: opening 36-character similarity ≥0.94; first-paragraph ending 24-character similarity ≥0.90 with ending-position differences x≤0.045 and y≤0.04; or mean-centered image fingerprint difference ≤7.5 with sufficient contrast. A matching opening/header alone, sparse text, or failed OCR cannot exclude a page.

On-device Vision hand-pose detection provides conservative occlusion evidence. Multiple confident joints must lie inside the central page region, cover sufficient area, and overlap at least three recognized lines. Fingers holding the edge, low OCR confidence, or a blank page alone do not qualify. General object occlusion, curvature, and blur are not universally detected. Suspected pages enter the recycle bin with a brief notice; automatic scanning stays enabled.

### Watermark text

Enter a watermark **phrase** in the page list to remove literal, case-insensitive matches from existing OCR text in the current job and future OCR results. Text-only PDF never embeds source images, so an image watermark from the source cannot appear as an image in the PDF.

This is not a generic image-watermark-removal algorithm. OCR can read a watermark as different characters, and it cannot reliably distinguish a watermark that matches body text. Removed text is not automatically restored. Review the Text page and PDF preview; stop filtering and re-run OCR from the source image, or correct text manually, if necessary.

Image PDFs, individual page images, and stitched images retain source appearance and **do not automatically remove image watermarks**. The app adds no watermark of its own. Text outputs continue applying the configured phrase filter.

### Recycle bin, restoration, and compatibility

Single/batch page deletion and job deletion move pages into the recycle bin, retaining JPEGs, thumbnails, OCR, original job metadata, ordering, time, and reason. Inspect items, select all or a subset, restore, or confirm permanent deletion. Removing the last job still creates an empty job. Restoring a deleted job recreates its identity, title, creation date, and watermark setting. Partial restores preserve the recorded order, and restored pages are exempt from immediate automatic rejection.

Backward decoding supplies defaults for fields missing in old indexes, including recycled items, OCR analysis, and edit flags. Upgrades do not force recognition over existing text. Delete, restore, and reorder transactions roll back in-memory changes if index commits fail. Permanent file cleanup shares a serial queue with exports, allowing queued exports to finish reading first. Recycled pages do not expire automatically and consume device storage until permanent deletion. Photos permanently deleted by older versions cannot be recovered.

### Text-PDF preview and TXT export

Finish stops automatic capture and waits for pending saves and OCR. After A4 or A5 is selected, `PDFExporter` uses CoreText and `UIGraphicsPDFRenderer` to paginate formatted paragraphs into selectable, copyable text-only PDF. PDFKit previews the file in-app. Closing preview exports nothing; only **Export PDF** opens the share sheet. TXT uses the same formatted text.

### Cropped images, image PDF, and stitched images

Image PDF places each saved scan on a paper page, preserving illustrations and layout. Separate-image export copies JPEGs in the current page order. Stitching arranges pages vertically on a 1242-pixel-wide canvas with proportional scaling and 16-pixel gaps. Each segment is at most 14000 pixels tall, about 17.4 megapixels; longer documents produce multiple segments. ImageIO decodes source images at the needed output size instead of allocating one unbounded book-sized bitmap. This is page cropping and stacking, not curved-page unwarping or panoramic blending.

Image outputs have previews and actions to export all images or only the current image. Exports are temporary copies; closing a preview cleans the copies rather than library scans. OCR failure does not block image export. Pending storage or missing image files still produces an error.

## Module map

| File | Responsibility |
| --- | --- |
| [ContentView.swift](PageFlow/ContentView.swift) | Main scanner UI, portrait/landscape layout, Start/Pause, Finish, and PDF preview. |
| [CameraScanner.swift](PageFlow/CameraScanner.swift) | Camera setup, live Vision analysis, orientation mapping, photo capture, perspective correction, and spread decisions. |
| [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) | Stability, page-turn detection, duplicate prevention, and continuous-capture state machine. |
| [OCRProcessing.swift](PageFlow/OCRProcessing.swift) | Text orientation, tilt compensation, block/row/paragraph order, marginal text, and complete-page duplicate checks. |
| [PageImageProcessor.swift](PageFlow/PageImageProcessor.swift) | Orientation-normalized outline selection, perspective crops, and gap-free spread splitting. |
| [ScanLibrary.swift](PageFlow/ScanLibrary.swift) | Local jobs, persistence, OCR, paragraph formatting, watermark text, deletion, PDF/TXT export. |
| [PageViews.swift](PageFlow/PageViews.swift) | Scan jobs, page list, batch deletion, text review, and correction. |
| [AutoCaptureGateTests.swift](PageFlowTests/AutoCaptureGateTests.swift) | Tests for auto capture, orientation mapping, paragraphs, PDFs, job deletion, and page deletion. |
| [OCRProcessingTests.swift](PageFlowTests/OCRProcessingTests.swift) | Reading order, footnote protection, numeric differences, and Vision integration with a generated rotated page. |
| [RecycleBinTests.swift](PageFlowTests/RecycleBinTests.swift) | Legacy migration, restart/subset restoration, rollback, permanent deletion, and image exports. |
| [PageImageProcessorTests.swift](PageFlowTests/PageImageProcessorTests.swift) | Odd-width split coverage and gutter boundary handling. |

## Validation and current limits

GitHub Actions runs `xcodebuild test` on a macOS runner, then signs, exports an IPA, and uploads to TestFlight. Automated tests cover stable capture, duplicate prevention, pause/resume, orientation mapping, Chinese and English paragraphs, multipage text PDFs, and persisted job/page deletion.

GitHub Actions validates Swift compilation, simulator tests, and release configuration. It cannot replace physical-iPhone testing. Test thin and thick books, different surfaces and lighting, time from page stability to capture completion, misses, duplicates, spread splitting, gutter text, OCR errors, and complex layouts.

This iteration also checks ten uninterrupted page turns; the one-second interval for automatic/manual capture; changed amounts not excluded as duplicates; isolated footers versus multiline footnotes; subset restore order after restarting; image output despite OCR failure; and bounded multi-segment stitching. Tests use authored text and synthetic images, not personal book photos from the user. The workflow retains `PageFlow-test-diagnostics` logs and xcresult for 14 days to support troubleshooting from Windows.

## Documentation rule for every iteration

README is the primary record of features, principles, and validation. Every functional iteration must update both language documents in the same commit, stating:

1. The user problem and feature change.
2. Modules, frameworks, or algorithms affected and why they were chosen.
3. Effects on continuous scanning, OCR, export, compatibility, or privacy.
4. Automated tests, GitHub build result, and physical-device checks still needed.
5. New limits, parameter changes, or incomplete plans, so planned work is never presented as shipped.

## Windows, TestFlight, and App Store release

Windows can edit, commit, and push this project. GitHub Actions macOS runners build, test, sign, and upload to TestFlight. The workflow is [.github/workflows/ios-testflight.yml](.github/workflows/ios-testflight.yml). Required secrets are `APPLE_TEAM_ID`, `APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, and `APP_STORE_CONNECT_API_KEY_P8`. Do not store them in the repository or documentation.

TestFlight is for testing and does not make an app searchable in the App Store. For public release, select a processed build in App Store Connect; complete store name, description, keywords, category, privacy-policy URL, support URL, screenshots, app icon, age rating, App Privacy answers, and export-compliance details; create an App Store version, select its build, complete App Review information, then choose **Add for Review / Submit for Review**. Users can search and download only after review approval and manual or automatic release.

The current store version is `0.1.0` and the Bundle ID is `cn.juanye.pageflow`. Each public update must increase the store version and pass review again. A higher TestFlight build number alone does not update the public App Store version.

Repository: <https://github.com/HarvinX02/pageflow-ios>

The earlier Chinese iteration record is [IMPLEMENTATION_AND_ITERATION.md](IMPLEMENTATION_AND_ITERATION.md).
