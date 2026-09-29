# PageFlow

<p>
  <a href="./README.md"><img alt="中文" src="https://img.shields.io/badge/中文-阅读中文文档-5c6570?style=for-the-badge"></a>
  <a href="./README.en.md"><img alt="English" src="https://img.shields.io/badge/English-Current%20document-1677ff?style=for-the-badge"></a>
</p>

An iPhone client for continuous book-page and document scanning. Choose single-page or two-page-spread mode, tap **Start scanning**, and the rear camera continuously analyzes the scene. It captures a high-quality image when a page is stable, then continues after a new page is turned without requiring a shutter tap per page.

PageFlow supports iOS 17+, single pages and spreads, portrait and landscape scanning, continuous page turns, OCR paragraph reconstruction, watermark-text filtering, page and job deletion, text-PDF preview, and TXT export. It is built with SwiftUI and Apple-native frameworks, with no third-party iOS dependencies.

## Workflow

1. Open the app, allow camera access, and select **Single page** or **Two-page spread**.
2. Tap **Start scanning**. The app automatically captures a high-resolution page when it is stable.
3. After capture, the status becomes “Scanned, turn page to continue.” A stable new page is scanned automatically; the app **does not pause itself**.
4. Tap **Pause scanning** only when you want to stop automatic capture. Preview remains active; tap Start to resume.
5. Use **Manual capture** for missed pages, weak page edges, or failed outline detection.
6. Open **Pages** to inspect thumbnails, reorder pages, edit OCR text, and delete several pages at once.
7. Tap **Finish**, choose A4 or A5, and wait for saving and OCR to complete. Review the text-only PDF before exporting; TXT is also available.

## Features, implementation, and principles

### Live camera and continuous capture

| Feature | Implementation | Reason |
| --- | --- | --- |
| Live preview and high-resolution capture | One `AVCaptureSession` configures `AVCaptureVideoDataOutput` and `AVCapturePhotoOutput`. Video frames make rapid decisions; photo output saves the final page. | Preview analysis does not require saving every frame, while final scans keep high resolution. |
| Isolated work queues | Camera setup, Vision analysis, and photo processing use separate serial queues. The main thread only updates SwiftUI state. | Vision and image work cannot stall preview or controls. |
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

These values are decision thresholds, not end-to-end scan-time guarantees. Focusing, photo capture, perspective processing, disk writes, and OCR all contribute to perceived latency. Any speed change must also be measured against missed pages, duplicate pages, and blur.

### Portrait, landscape, and spreads

Portrait, upside-down portrait, and both landscape orientations are supported. A shared orientation mapping updates preview, Vision analysis, green-outline coordinates, and photo rotation together. After a device rotation the current scene must become stable again, while the last captured-page fingerprint is retained so rotating the phone does not duplicate a page.

Landscape is recommended for spreads so both leaves and outer edges fit in frame. In landscape, the lower status area, thumbnails, and control area are hidden to maximize camera height. The top toolbar keeps mode selection and Start/Pause; **More** (`…`) contains Manual capture and Finish.

### Perspective correction and spread splitting

The high-resolution photo is inspected again for page corners. Core Image `CIPerspectiveCorrection` flattens an angled page. If corners are unreliable, the full image is retained so body text is not cropped.

Spread mode splits only after confirming adjacent page outlines or a sufficiently wide book page. It prefers the darker book gutter as the split location and uses the midpoint only if a reliable gutter is absent. A single portrait page is never forcibly split into halves.

Curved gutters, glare, shadows, fingers, and incomplete page framing still affect results. An overhead stand, even light, and complete visible page edges substantially improve reliability.

### Local data, OCR, and paragraphs

[ScanLibrary.swift](PageFlow/ScanLibrary.swift) stores original JPEGs, thumbnails, and the `library.json` index in Application Support on the iPhone. Save operations are serialized and the index is written atomically. Scan content stays on-device by default; an iOS share sheet receives a file only when the user exports it.

Final OCR uses Vision `VNRecognizeTextRequest` in accurate mode, with Simplified Chinese and English preferred. Pages are recognized in the background so scanning is not blocked. The Text tab can re-run OCR and allow manual editing.

`OCRParagraphFormatter` orders recognized lines vertically and infers paragraph breaks from indentation, line spacing, and short lines. Chinese lines join directly; English words receive spaces. This produces readable paragraphs instead of reproducing raw image coordinates. The rules target single-column body text; columns, tables, footnotes, equations, and paragraphs spanning pages need review in the Text tab.

### Watermark text, pages, and scan-job deletion

Enter a watermark **phrase** in the page list to remove literal, case-insensitive matches from existing OCR text in the current job and future OCR results. Text-only PDF never embeds source images, so an image watermark from the source cannot appear as an image in the PDF.

This is not a generic image-watermark-removal algorithm. OCR can read a watermark as different characters, and it cannot reliably distinguish a watermark that matches body text. Removed text is not automatically restored. Review the Text page and PDF preview; stop filtering and re-run OCR from the source image, or correct text manually, if necessary.

The Scan Jobs screen has a toolbar trash button for the current job. Any job can also be deleted by a long press or swipe. Confirmation is required. Deleting a job removes its scan pages, thumbnails, and OCR text. When the last job is removed, the app creates an empty job so the camera can continue scanning. The page list supports selection, multi-select, Select All, and batch page deletion.

### Text-PDF preview and TXT export

Finish stops automatic capture and waits for pending saves and OCR. After A4 or A5 is selected, `PDFExporter` uses CoreText and `UIGraphicsPDFRenderer` to paginate formatted paragraphs into selectable, copyable text-only PDF. PDFKit previews the file in-app. Closing preview exports nothing; only **Export PDF** opens the share sheet. TXT uses the same formatted text.

## Module map

| File | Responsibility |
| --- | --- |
| [ContentView.swift](PageFlow/ContentView.swift) | Main scanner UI, portrait/landscape layout, Start/Pause, Finish, and PDF preview. |
| [CameraScanner.swift](PageFlow/CameraScanner.swift) | Camera setup, live Vision analysis, orientation mapping, photo capture, perspective correction, and spread decisions. |
| [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) | Stability, page-turn detection, duplicate prevention, and continuous-capture state machine. |
| [ScanLibrary.swift](PageFlow/ScanLibrary.swift) | Local jobs, persistence, OCR, paragraph formatting, watermark text, deletion, PDF/TXT export. |
| [PageViews.swift](PageFlow/PageViews.swift) | Scan jobs, page list, batch deletion, text review, and correction. |
| [AutoCaptureGateTests.swift](PageFlowTests/AutoCaptureGateTests.swift) | Tests for auto capture, orientation mapping, paragraphs, PDFs, job deletion, and page deletion. |

## Validation and current limits

GitHub Actions runs `xcodebuild test` on a macOS runner, then signs, exports an IPA, and uploads to TestFlight. Automated tests cover stable capture, duplicate prevention, pause/resume, orientation mapping, Chinese and English paragraphs, multipage text PDFs, and persisted job/page deletion.

GitHub Actions validates Swift compilation, simulator tests, and release configuration. It cannot replace physical-iPhone testing. Test thin and thick books, different surfaces and lighting, time from page stability to capture completion, misses, duplicates, spread splitting, gutter text, OCR errors, and complex layouts.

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
