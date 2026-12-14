<p align="center">
  <img src=".github/assets/pageflow-cover.svg" alt="PageFlow · Capture. Refine. Keep." width="100%">
</p>

<h1 align="center">PageFlow · 卷页扫描</h1>

<p align="center">Keep the page. Take the content with you.<br>Document scanning, image enhancement, and text recognition for paper and books.</p>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img alt="iOS 17+" src="https://img.shields.io/badge/iOS-17%2B-172B4D?style=flat-square">
  <img alt="Android 8+" src="https://img.shields.io/badge/Android-8.0%2B-172B4D?style=flat-square">
  <img alt="Android ARM64" src="https://img.shields.io/badge/APK-ARM64-B74738?style=flat-square">
</p>

<p align="center">
  <a href="#download">Download</a> · <a href="#workflows">Workflows</a> · <a href="#updates">What's new</a> · <a href="#documentation">Documentation</a> · <a href="#archive">Full record</a>
</p>

---

<a id="download"></a>

## Start here

| Platform | Get PageFlow | Requirements |
| :--- | :--- | :--- |
| **Android** | **[↓ Download APK · 2.0.0 beta](https://github.com/HarvinX02/pageflow/raw/refs/heads/main/PageFlow-Android-2.0.0.apk)** | Android 8.0+ · ARM64 · about 95 MiB |
| **iOS** | **[↓ Download on the App Store · 卷页扫描](https://apps.apple.com/cn/app/id6817273407)** | iOS 17+ |

The Android APK is also in the repository root. Open it on your phone and follow the installation permission prompt. The existing package ID and signing identity are retained for upgrades. Export a backup before uninstalling.

<details>
<summary>Android 2.0.0 checksum and previous version</summary>

SHA-256: `c6d21e2404d043eb32c1c5f66f770f18b388a1b0310755ae1706a20c43149cc2`

[Previous APK · 0.2.2-android.3](./PageFlow-Android-0.2.2.apk) · Android does not support an in-place downgrade.

</details>

<a id="workflows"></a>

## One app. Two ways to work.

| 01 · Document scanning | 02 · Text recognition |
| :--- | :--- |
| **Keep the page's appearance, with a clearer image.** | **Turn book pages into text you can organize.** |
| Capture with a margin around the detected page, then enhance automatically. | Continuous capture, on-device OCR, and image/text comparison. |
| Switch between originals and enhanced images; crop four corners and regenerate. | Keep existing correction, search, tags, and optional cloud enhancement. |
| Tap images for full-screen viewing, zoom, and pan. | Local recognition needs no upload; cloud recognition requires consent. |
| Preview before exporting image-based **Word / PDF**. | Export text, images, and enhanced documents through the corresponding tools. |

**Document scanning:** Choose → Capture → Inspect / crop → Enhance → Preview and export.

**Text recognition:** Choose → Capture continuously → Recognize locally → Review → Organize and export.

> Word embeds one scan image per page; it does not contain editable OCR text. Android previews Word image content using a PDF with the same images and page order. Margins may differ in an external Word reader.

**In the 2.0 beta**, choose a workflow to start a new document or tap a recent document to resume it. Import photos, images, or PDFs for enhancement or local OCR. Filter by workflow or favorites, and search titles, tags, and recognized text. Document scans do not run OCR automatically.

**Need just a few pages?** Reorder pages in the document preview, then export the current page, a range, or the entire document. The export name and selection only affect the copy. Settings also brings together appearance, capture feedback, cloud recognition permissions, and page recovery.

<a id="updates"></a>

## What's new

| Date | Change |
| :--- | :--- |
| **2026.12.14 · 2.0 beta** | Start a scan, recognize text, or import from Home. Reopen recent and favorite documents, organize pages, preview a page range, and customize appearance and capture feedback. The App Store link still points to the public release. |
| **2026.12.10** | Unified iOS and Android in `pageflow`, with an Android APK and both scanning workflows. |
| **2026.12.09** | Start screen, dedicated document scanning, full-screen zoom, and export confirmation. |
| **2026.12.08** | Enhancement adjustments for background noise, text edges, and red stamps. |

Enhancement settings: background **0.82** · contrast **1.14** · brightness **0.018** · saturation **1.08** · sharpening **0.45**. iOS uses Core Image and Android uses OpenCV; their output differs. The background is not forcibly replaced with pure white. Parameter details and limits remain in the full record below.

<a id="documentation"></a>

## Find your way around

| Destination | Contents |
| :--- | :--- |
| [iOS source](PageFlow/) · [Android source](Android/) | Platform implementations |
| [Version record](CHANGELOG.md) | Iteration index |
| [Privacy](docs/PRIVACY.md) | Local data, cloud consent, and credentials |
| [Local OCR](docs/PPOCRV5_LOCAL_INTEGRATION.md) | PP-OCRv5 sources, integration, and validation |
| [MiniCPM](docs/MINICPM_OCR_INTEGRATION.md) · [SoMark OXR](docs/OXR_INTEGRATION_AND_COMPARISON.md) | Optional cloud recognition and its limits |
| [Earlier implementation notes](IMPLEMENTATION_AND_ITERATION.md) | Original design and iteration context |

<a id="archive"></a>

## Full record, when you need it

All previous content is preserved below. Dated records describe implementation and validation at that time; historical version numbers are not the current version. Refer to the overview and recent updates for platform differences.

<details>
<summary><strong>Original project introduction</strong></summary>

# PageFlow

<p>
  <a href="./README.md"><img alt="中文" src="https://img.shields.io/badge/中文-阅读中文文档-5c6570?style=for-the-badge"></a>
  <a href="./README.en.md"><img alt="English" src="https://img.shields.io/badge/English-Current%20document-1677ff?style=for-the-badge"></a>
</p>

[Full build history](CHANGELOG.md) · [App source and reproducible build guide](docs/APP_REPRODUCIBILITY.md)

An iPhone client for continuous book-page and document scanning. Choose single-page or two-page-spread mode, tap **Start scanning**, and the rear camera continuously analyzes the scene. It captures a high-quality image when a page is stable, then continues after a new page is turned without requiring a shutter tap per page.

PageFlow supports iOS 17+, single pages and spreads, portrait and landscape scanning, continuous page turns, retained originals, manual corner/rotation/color edits, image/text comparison, line correction, search/tags, photo/PDF imports, document backups, OCR paragraph reconstruction, header/footer filtering, watermark-text filtering, recoverable page/job deletion, text and image PDF previews, separate images, stitched images, and TXT export. Capture, default fine-tuned PP-OCRv5 recognition, and duplicate decisions run on-device. Optional MiniCPM or SoMark OXR cloud enhancement requires explicit upload consent; MiniCPM needs a user-provided API key, while OXR Free Preview needs no key. Enhanced documents preview tables, formulas, and embedded figures, with PDF viewing/sharing and static HTML, Markdown, and JSON exports.

</details>

<details>
<summary><strong>Recent features and complete iteration history</strong></summary>

## December 10, 2026: Android APK and a unified pageflow repository

The repository now contains both platforms: iOS sources remain in `PageFlow/`, and Android sources are in `Android/`.

Android installer: [PageFlow-Android-0.2.2.apk](./PageFlow-Android-0.2.2.apk). Version `0.2.2-android.3` supports ARM64 phones running Android 8.0 or later. Open the downloaded APK on the phone and follow Android's installation permission prompt. The existing Android package ID and signing identity are retained for upgrades that preserve scan data.

Android adds the Document scanning / Text recognition start screen, separate tasks, padded paper detection, automatic image enhancement, original/enhanced tabs, manual cropping with regenerated enhancement, full-screen image zoom, and preview confirmation before PDF or image-based Word export. Word content is previewed as a PDF using the same scan images and page sequence; margins may vary in external Word viewers.

Android uses OpenCV background normalization with blend strength `0.82`, contrast `1.14`, brightness `0.018`, saturation `1.08`, and luminance sharpening `0.45`. iOS uses Core Image; the implementations differ and do not promise pixel-identical results. Existing Android local OCR, proofreading, cloud recognition, and related exports remain available.

## December 9, 2026: full-screen image previews and export confirmation

Tap original, manually cropped, or enhanced document scans to view them full screen. Pinch to zoom, pan to inspect details, or double-tap to change zoom. Higher-resolution images load on demand to help inspect text, stamps, and page edges.

PDF and image-based Word now open the actual file in a preview before sharing. Check the pages, then choose Confirm export to save or share, or return to make adjustments. Exported images use the current crop and enhancement.

## December 9, 2026: start screen and dedicated document scanning

Choose Document scanning or Text recognition when opening the app. Tasks are stored separately; existing tasks remain in Text recognition.

Document scanning retains padding around detected paper and applies image enhancement after capture. Open saved scans from the top-right corner to switch between Original preview and Image enhancement. Manual corner cropping regenerates enhancement from the retained original. PDF and image-based Word exports are available. Text recognition retains its existing scanning, OCR, proofreading, and cloud enhancement tools.

## December 8, 2026: image enhancement parameters for paper, text, and red stamps

To address uneven paper backgrounds, soft text, and faint red stamps, the Enhancement pipeline now applies document enhancement, followed by contrast, brightness, and saturation adjustments, then luminance sharpening. The parameters were committed on the evening of December 8 and subsequently included in the December 9 test versions.

| Parameter | Current value | Purpose |
| --- | --- | --- |
| Document enhancement `documentEnhancerAmount` | `0.82` (previously `0.72`) | Strengthen paper/content separation and reduce background discoloration. |
| Contrast `enhancementContrast` | `1.14` | Increase tonal separation between text and paper. |
| Brightness `enhancementBrightness` | `0.018` | Gently brighten the paper background. |
| Saturation `enhancementSaturation` | `1.08` | Strengthen colored content, including red stamps. |
| Sharpening `enhancementSharpness` | `0.45` | Improve text and stamp edge definition. |

The color adjustments and sharpening also run when the document enhancer is unavailable or produces no output. Document scanning uses this processing after capture and manual cropping, while retaining the original separately. Saturation affects the whole image rather than red alone. The processing does not force paper backgrounds to solid white; results depend on lighting, shadows, and capture quality.

## November 16, 2026: bundled fine-tuned PP-OCRv5 becomes the default local OCR

The supplied Chinese stage4 fine-tuned recognizer and official English/general baseline run offline in the app. Their original hashes match the local training artifacts. Direct PIR-to-ONNX conversion passed 30 numerical parity cases. ONNX Runtime 1.24.2, also pinned for iOS, ran all six delivery samples, including Chinese `跳蚤市场以及其` and English `DISTILLERY`.

These are line recognizers: local Vision still proposes page direction and line/character geometry; rectified crops and long-line chunks feed PP-OCRv5 for the saved wording. Every primary line is processed. A non-CJK Chinese result triggers the English model using the delivery routing rule. Missing assets or inference errors fail explicitly instead of silently substituting Apple wording. Scanner and page menus allow choosing Apple Vision; existing text and edits are retained, and live capture/deduplication uses its existing pipeline. See [integration notes](docs/PPOCRV5_LOCAL_INTEGRATION.md) for provenance, reproduction, and limitations. Commit `9d4490a` passed all **174 iOS tests**, including 31 PP-OCRv5 cases, nine deployment-version regression tests, Release archiving, App Store export, Mach-O/plist compatibility checks, and strict nested signatures in [build 48](https://github.com/HarvinX02/pageflow-ios/actions/runs/44079163251). Apple accepted **`0.2.1 (48)`** and the App Store Connect API confirmed **`VALID`**. The ONNX framework declaration now matches its generated stub at iOS 17.0 instead of 15.1; the app still supports iOS 17+. Real CN/EN fixtures and the eight-line full-page path passed. Public App Store submission remains a separate step; historical build 38 has been publicly released.

## November 1, 2026: direct iPhone access to SoMark OXR

Enhancement now offers OXR Free Preview with China/global endpoints. The iPhone calls SoMark's official HTTPS API directly, without a computer, model deployment, registration, or API key. MiniCPM remains available; both engines retain independent results for the same page, with PDF, static HTML, Markdown, and JSON exports. Changing services cancels the old queue, disables automatic uploads, and requires new consent. Manual corrections remain independent, and both results survive backup/restore.

When OXR figure or chemical-structure output references a server-local asset path, the app embeds a JPEG crop from the retained input using the returned coordinates. Rendering supports embedded PNG/JPEG and mhchem equations while blocking remote images and SVG data URLs. Chemical structures are retained as pictures, without editable molecular structures or SMILES output in this integration. The official free API can queue, throttle, or stop and has no stability guarantee; it is labeled Free Preview.

A synthetic 1200×800 image returned HTTP 200 with text, a table, and coordinates from the China endpoint; no personal scans were uploaded. Commit `fd6d6b9` passed all 143 iOS tests, including six new cases, Release archiving, signed export, and TestFlight upload in [GitHub Actions build 38](https://github.com/HarvinX02/pageflow-ios/actions/runs/41217833765). Apple returned `UPLOAD SUCCEEDED with no errors` for `0.1.1 (38)`. Portrait/landscape browser checks and native iPhone simulator table/formula/chemical-equation samples passed review. This historical build has since been publicly released. See the [integration and capability comparison](docs/OXR_INTEGRATION_AND_COMPARISON.md) for published scores and license limitations.

## October 30, 2026: MiniCPM cloud document enhancement

### Export correction: static HTML, matching Markdown source, and PDF viewing

The previous HTML body depended on JavaScript, so file viewers that disabled scripts showed a blank page. Export now renders locally first and writes static HTML with content and embedded fonts, without scripts or network requests. Single-page Markdown no longer inserts a page heading and shares its text generator with the Source panel; multipage exports retain page boundaries. External Markdown viewers still need HTML-table and LaTeX support for rich rendering.

The enhanced page has a PDF tab, and its sharing menu offers View PDF for individual pages or the entire task, with continuous viewing and sharing. Enhanced PDFs use the same document content and render locally into paginated A4 pages with tables and formulas. New regressions check Markdown text equality, actual HTML files with JavaScript disabled, long-table pagination, final-page retention, and nonblank PDF pixels. Build 37 passed all 137 tests and uploaded `0.1.1 (37)` to TestFlight.

Re-export existing enhancement results without uploading or recognizing them again. Long tables span pages but continuation pages currently do not repeat the header. PDFKit text extraction may reorder low-baseline symbols such as underscores in complex layouts; fixed-page display is unaffected. The [enhanced PDF sample](docs/examples/enhanced-export-preview.pdf), [first-page image](docs/examples/enhanced-export-preview.png), and [HTML screenshot with scripts disabled](docs/examples/enhanced-html-no-javascript.png) use synthetic content exported through the actual app code.

The iPhone connects directly to the China or global ModelBest MiniCPM-OCR 1.0 document-parsing API. Open **Enhancement** from the scanner or page list, save the selected region's API key, and approve uploads before submitting a page or the document's unfinished pages. Automatic enhancement of new captures/imports is optional. A serial network queue runs independently of capture; authentication, quota, throttling, and network failures remain retryable per page.

Cloud results are stored separately from local OCR and manual corrections. The page-detail enhancement tab previews document Markdown, HTML tables, and LaTeX formulas using bundled Markdown, KaTeX, sanitization code, and fonts, without fetching remote preview resources. Dedicated sharing exports PDF, static HTML, Markdown, or structured JSON. Existing local-OCR text/image PDF and TXT exports retain their original data source.

Keys stay in a region-specific, device-only Keychain item and are excluded from Git, task storage, backups, and exports. Uploads default to off. Revoking permission cancels pending local requests but cannot retract documents already delivered to the provider. Results survive task backup/restore; late responses cannot replace deleted/recropped pages or manual text. MiniCPM-OCR 1.0 currently advertises zero pricing, without a permanent-free or unlimited-use guarantee. Jev scoring is not integrated in this iteration.

Validation: browser checks passed at 390×844 and 844×390 for table/formula rendering, viewport overflow, script sanitization, and zero remote requests; actual static HTML files also displayed with JavaScript disabled. [GitHub Actions build 37](https://github.com/HarvinX02/pageflow-ios/actions/runs/41068703899) passed 137 iOS tests, including 12 enhancement/export tests, Release archiving, signed export, and TestFlight upload as `0.1.1 (37)`. Native iPhone simulator table/formula screenshots and all five enhanced PDF pages were visually checked. Build 33 with 134 tests remains the original integration baseline. Real-document accuracy and personal-account quotas still require device testing. See the [integration notes](docs/MINICPM_OCR_INTEGRATION.md) and [privacy notes](docs/PRIVACY.md).

Changing service regions revokes upload consent and disables automatic enhancement. Simulator tests use local ad-hoc signing to exercise real Keychain storage without a development certificate; distribution archiving retains the existing App Store signing/export flow.

Apple's upload API confirmed that approved version `0.1.0` is closed to new builds (`90186` / `90062`), so this update raises the source version to `0.1.1`. Build 31 passed 134 tests, archiving, and signing, but its upload was rejected for the old version and is not recorded as uploaded.

## October 12, 2026 fix: visual fallback for symbol-only pages (build 28 verified)

Previously, automatic capture treated a frame as having no page when Vision found neither a usable complete rectangle nor enough text regions. Pages containing only symbols, illustrations, or patterns could therefore produce zero scans. This iteration adds `ScannerVisualPageDetector`: when rectangle detection fails or yields no usable candidate, and text detection provides no page evidence, it checks a low-resolution grayscale grid for local edges, contrast, and printed coverage; qualifying content uses a slightly inset full-frame region and enters the existing stability gate. Real rectangles remain preferred, and a flat background does not trigger from brightness alone.

The fallback preserves the original image and existing perspective/spread processing and does not depend on OCR, so an image with empty OCR can still be saved. Regression tests cover a content-only symbol page, a flat background, and a smooth lighting gradient. Commit `2c913e7` passed [GitHub Actions build 28](https://github.com/HarvinX02/pageflow-ios/actions/runs/38196159915) with 125 tests, Release archiving, signed App Store IPA export, and TestFlight upload. Real symbol and pattern pages still need iPhone verification.

## October 9, 2026 iteration: duplicate guards, spread splitting, and PDF layout

This iteration addresses three physical-device reports and was validated by [GitHub Actions build 27](https://github.com/HarvinX02/pageflow-ios/actions/runs/37890531333). Commit `c0960e0` produced version `0.1.0 (27)`. All 122 tests, Release archiving, signed IPA export, and TestFlight upload succeeded. Continuous page-turn speed, difficult gutters, and OCR accuracy still require a real iPhone.

- **Capture timing**: after a successfully processed photo, capture remains blocked for `1.5` seconds. The first page needs `0.28` seconds of stability; a later page needs `0.48` seconds. If a turn happens between analyzed frames, structural change must persist for `0.90` seconds across at least four stable frames; elapsed time alone never forces a capture.
- **Live duplicate guard**: roughly every `0.35` seconds, fast OCR reads the first eight alphanumeric characters of the live page. The gate retains the openings of the two most recent successful captures. If the opening is identical or differs by at most one character and the grayscale fingerprint distance is below `0.045`, it keeps waiting for a turn instead of capturing again during a flip.
- **Post-save duplicate review**: OCR completion reviews only the two preceding pages. The eight-character opening and numeric tokens must agree, plus either body-text evidence or body-text plus visual-fingerprint evidence. The existing full-page rule remains for long OCR results. A matching opening, header, sparse text, or failed OCR alone never deletes a page.
- **Spread gutter**: the center `28%`–`72%` of the image is scanned column by column for a dark band that persists across most rows, with separate strong and moderate continuity thresholds. Scattered text is rejected as a gutter. Without a reliable band, splitting falls back to the midpoint, with integer, gap-free regions covering every pixel.
- **PDF row layout**: export groups OCR fragments using the median row baseline and a shared tolerance before sorting them by x position. CoreText still draws native glyph proportions, preventing one horizontal line from becoming several slanted or mismatched-size fragments in portrait PDFs.

## October 5, 2026 iteration: direction-aware landscape controls

This iteration applies the approved visual sample to the landscape scanner UI. For physical clockwise `+90°` (`landscapeLeft`), the toolbar is a horizontal row at the top, Start/Pause is centered at the bottom, and the scan status is centered on the right. For physical counterclockwise `-90°` (`landscapeRight`), Start/Pause moves to the top with extra Dynamic Island clearance, the toolbar moves to the bottom, and the scan status is centered on the left. Toolbar icons, the Start/Pause icon, and the complete scan-status pill (background, icon, and text) rotate by the corresponding `+90°` or `-90°`. The camera preview remains aspect-fill with transparent overlays, and there is no `180°` landscape branch.

Based on device feedback, this change swapped the clockwise/counterclockwise mapping while retaining the direction-angle regression test. Its build 25 validation remains below as historical context; build 48 has completed Apple processing; build 38 has been publicly released.

## Latest Apple-processed build: 0.2.1 (48)

Commit `9d4490a` passed all **174 iOS tests**, including 31 PP-OCRv5 cases, nine deployment-version regression tests, Release archiving, App Store export, Mach-O/plist compatibility checks, and strict nested signatures in [build 48](https://github.com/HarvinX02/pageflow-ios/actions/runs/44079163251). Apple accepted **`0.2.1 (48)`** and the App Store Connect API confirmed **`VALID`**. The ONNX framework declaration now matches its generated stub at iOS 17.0 instead of 15.1; the app still supports iOS 17+. Real CN/EN fixtures and the eight-line full-page path passed. Public App Store submission remains a separate step; historical build 38 has been publicly released.

Regression coverage retains automatic capture, deduplication, page splitting, PDF layout, manual corrections, imports, recovery, and both cloud providers. New tests cover local decoding, image preprocessing, real model inference, concurrency, full-page line rectification, long-line planning, engine selection, and error propagation. Simulator results do not establish iPhone accuracy or throughput; real pages still require device evaluation.

## October 4, 2026 iteration: landscape UI and rotation-lock regression

This iteration fixes disappearing and unstable landscape controls reported during device testing. `b46874f` first made SwiftUI choose the landscape layout from the actual window size, preventing the physical gravity direction from switching controls before the interface rotation completed. After build `0.1.0 (21)` passed CI and uploaded, testing showed that a device with portrait orientation lock keeps a portrait window size, so the landscape controls disappeared. `4700cd6` adds a stable physical-orientation fallback: normal rotations prefer the window size, while rotation lock uses the CoreMotion direction from `CameraScanner`. The camera preview still uses `AVCaptureDevice.RotationCoordinator`; the transparent left rail, centered top status, and right-side Start/Pause placement remain unchanged.

Build `21` records the window-size regression; build `22` passed GitHub Actions tests, archiving, and TestFlight upload. A real iPhone must still verify ordinary rotation, portrait lock, both landscape directions, full-screen preview, and button interaction; CI cannot replace physical-camera validation.

## Current fixes: recognition, stable capture, orientation, visibility, and typography

**Historical validation: build 28 passed and was uploaded to TestFlight.** Continuous page turns, the `1.5`-second interval after successful capture, green-outline crops, retained originals, recycle-bin protection, and text PDF/TXT page order remain in place. The new symbol-page fallback, duplicate, gutter-splitting, and PDF-row fixes still need physical-device checking.

| User problem | Implementation and principle | Limits |
| --- | --- | --- |
| Remaining OCR errors and missing rows | After primary accurate OCR, plan up to six actual pixel crops for uncertain/small text, close alternatives, and rows suggested by independent text geometry. Enhance, reread and map back to the page. | Conflicting numbers are not silently replaced. Recovered rows and disagreements require review; zero errors are not promised. |
| Stable scene still does not capture | Every 24×32 fingerprint cell averages 64 area samples, reducing false changes from tiny corner shifts across strokes. Live OCR reads the first eight characters; briefly missing real outlines can be reused for at most 220ms only when content difference is below 0.035. Sustained structural change can confirm a turn missed between analyzed frames. | First/later stability is 0.28s/0.48s with at least three frames; cross-frame turns need 0.90s and at least four frames; the post-capture interval is 1.5s. There is no timeout-triggered forced capture. |
| Landscape capture under rotation lock | CoreMotion gravity works independently of interface rotation lock. Automatic, fixed portrait and fixed left/right landscape modes share orientation across preview, outline and photo. | Flat or diagonal positions retain the last reliable orientation; a manual mode is available. Orientation freezes during capture. |
| Bottom controls obscure portrait preview | The chevron at the right of the top toolbar collapses/expands bottom status and controls; when collapsed, the expand chevron moves to the lower-right corner while Start/Pause stays centered at the bottom of the screen. | Collapsing does not pause scanning. Landscape uses a top or bottom toolbar according to rotation. |
| Inconsistent and stretched text | Cluster body line heights per page, use one system font family/weight and a few size levels. CoreText draws natural glyph proportions at scanned line/column positions. | Exact source fonts, colors and table rules are not reproduced. An unusually long corrected line may need a smaller font to fit its column completely. |

Re-export existing documents to apply new typography; recognition improvements require reprocessing the page. Line corrections retain their boxes, while free-form edits retain current text and explicit line breaks without restoring stale OCR. Original-layout text PDF, scan-image PDF, individual images and stitched images remain separate outputs.

Open the header **… → Scan orientation** for automatic/fixed landscape; in portrait, use the top-right down chevron to hide bottom controls and the lower-right up chevron to restore them. Clockwise landscape puts the toolbar at the top, Start/Pause at the bottom and status on the right; counterclockwise puts them at the bottom, top and left, with corresponding icon rotation. Review candidates and recovered rows in **Pages → Compare / Line correction**; choose **Finish → Original-layout text PDF preview** and inspect before sharing. Bulk reprocessing protects manual corrections; confirmed single-page recognition replaces that page's edits.

</details>

<details>
<summary><strong>Usage workflow</strong></summary>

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

</details>

<details>
<summary><strong>Feature details and earlier records</strong></summary>

## September 30, 2026 iteration (historical baseline)

This iteration addressed sideways/spread OCR ordering, headers and footers inside body text, repeated capture, image exports, and recovery. At that time every successful photo started a **one-second minimum interval**; the current implementation uses `1.5` seconds and adds live opening-text duplicate prevention and cross-frame turn stabilization.

The previous iteration, [GitHub Actions build 11](https://github.com/HarvinX02/pageflow-ios/actions/runs/36696664484) passed Xcode compilation, all 46 simulator tests (zero failures), signed archiving, IPA export, and TestFlight upload. The validated code commit is `e44811c`; the uploaded version is `0.1.0 (11)`, available for updating after Apple finishes processing. Real books, hand occlusion, and lighting still require physical-device validation.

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

- **Page outline**: `VNDetectRectanglesRequest` looks for four page corners. Single-page candidates use view-center and reliable-gutter evidence; spread mode evaluates several candidates for adjacent, similar-sized pages.
- **Text and visual fallback**: when rectangles repeatedly fail or produce no usable candidate, `VNDetectTextRectanglesRequest` runs no more often than every 0.9 seconds. It detects geometry without recognizing characters or depending on Chinese support in fast OCR. If text also provides no page evidence, `ScannerVisualPageDetector` checks local edges, contrast, and printed coverage in a 24×32 grayscale grid. Sufficient evidence provides a frame candidate; single-page mode still checks the gutter.
- **Stability gate**: [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) compares corner movement and a low-resolution grayscale fingerprint. The first page needs about `0.28` seconds of stability; a later page needs about `0.48` seconds before a photo request. If the turn was missed between analyzed frames, structural change must persist for about `0.90` seconds and four stable frames.
- **Duplicate prevention**: after capture, the state machine stores the page fingerprint and waits for a turn. Matching content is not captured again; only substantially different content starts a new stability window.
- **Start and Pause**: Start enables continuous automatic capture. Pause disables only automatic capture. A successful scan never pauses the app by itself.
- **1.5-second interval**: the successful photo-processing callback sets `cooldownUntil = systemUptime + 1.5`. Automatic and manual capture both check that deadline. Pause, mode changes, and session resets retain it. Video observations and photo callbacks use one monotonic clock. Stability/turn evidence keeps updating during the interval; failed photos do not start a success interval.
- **Two-stage duplicate handling**: live fast OCR runs about every `0.35` seconds, normalizes the first eight characters, and combines them with the two recent opening strings and grayscale fingerprints. After storage, the two recent pages are reviewed with OCR, numeric tokens, body similarity, and visual fingerprints. Video frames that never trigger a photo do not create files or recycle-bin items.

These values are decision thresholds, not end-to-end scan-time guarantees. Focusing, photo capture, perspective processing, disk writes, and OCR all contribute to perceived latency. Any speed change must also be measured against missed pages, duplicate pages, and blur.

The 24×32 live fingerprint averages an 8×8 set of distributed samples in every cell, with a local 3×3-pixel average at each sample. This reduces aliasing between fine strokes and slightly moving corners. A missed real rectangle can only reuse corners for 220ms when current content difference is below 0.035. When the analyzed frames missed the physical turn, a mean-normalized difference of at least 0.018 plus at least 24% changed local edge structure must persist for 0.90s and four stable frames before treating the page as new. A repeated normalized eight-character opening with fingerprint distance below 0.045 also keeps the gate in the unchanged-page state. Exposure/contrast changes and minor shifts are compensated; waiting alone never captures a page. Autofocus state explains ongoing image changes and is not an independent indefinite block on stable content.

### Portrait, landscape, and spreads

Automatic orientation uses CoreMotion gravity at 10Hz, falling back to the accelerometer when device motion is unavailable. A planar component ≥0.45, dominant axis ≥0.55 and axis magnitude difference ≥0.15 identify a candidate, which must persist for 0.25 seconds. Nearly flat, diagonal or unreliable readings retain the last reliable orientation. **… → Scan orientation** also offers fixed portrait and left/right landscape, including while iOS rotation lock is enabled.

Preview, Vision analysis, green outline and photo share that orientation. The preview uses `AVCaptureDevice.RotationCoordinator`'s preview angle, photos use its separate capture angle, and video frames remain at zero rotation before Vision interprets the current orientation. It freezes during capture; stale outline messages from another orientation are ignored. A changed orientation requires stability again while retaining the last-page fingerprint. This controls scanning and does not change the iOS Control Center rotation-lock setting.

The camera preview uses fill mode across the screen. The top and landscape-left toolbars are transparent overlays rather than filled bands. Landscape capture automatically hides the bottom area, keeps icon actions in the standard upright direction on the left, and places Start/Pause at mid-right. In portrait, Start/Pause stays centered at the bottom; the top-right header chevron hides/shows the bottom area and remembers the preference across launches, while the lower-right chevron restores it. Hiding controls itself never changes capture state.

### Green-outline crop, centered single leaf, and spread splitting

`CameraScanner` freezes the live green quadrilateral when capture starts, compensates video/photo field-of-view differences from their aspect ratios, and applies Core Image `CIPerspectiveCorrection` in upright photo coordinates. The outline stays frozen while the photo is processed. Storage never redetects or tightens the outer crop. Video stabilization is disabled to reduce preview/photo framing differences.

Single-page mode prefers a rectangle containing the view center. A 24×32 grayscale grid seeks a persistent dark gutter across several rows in a whole-book candidate and retains the center-side leaf. A center too close to the gutter requires re-aiming; ordinary landscape paper without a reliable gutter keeps its full outline. In spread mode, after orientation checking, an aspect ratio above 1.12 permits a central-gutter split. The center 28%–72% is scanned for a dark band with strong and moderate continuity thresholds; scattered text is rejected, and the midpoint is used only when no reliable band exists. Integer, disjoint regions cover every pixel, including odd widths.

Ordinary upright captures only normalize camera metadata. Sideways text geometry triggers OCR direction comparisons at 90°/180°/270°. Rotation counts and leaf regions are inverse-mapped through the perspective transform to the complete camera original, so later four-corner editing starts from the correct leaf. Four-corner perspective correction cannot fully flatten curved book text. Movement between video detection and photo capture can still shift content.

### Local data, OCR, and paragraphs

[ScanLibrary.swift](PageFlow/ScanLibrary.swift) stores processed scan JPEGs, thumbnails, and `library.json` in Application Support. Image preparation is serial background work. MainActor commits atomic index snapshots in mutation order, preventing older background snapshots from overwriting an edit or restore. Capture recovery manifests cover interruptions between image writes and index commits. Content remains local; exports use the iOS share sheet.

Final recognition in [OCRProcessing.swift](PageFlow/OCRProcessing.swift) defaults to the [bundled PP-OCRv5 models](docs/PPOCRV5_LOCAL_INTEGRATION.md): Vision supplies direction and line geometry, while the fine-tuned Chinese / official English recognizers supply saved wording. Apple Vision remains an explicit menu choice. It retains line text, coordinates, confidence, raw OCR, formatted text, and a 32×32 grayscale fingerprint. Request tokens prevent late results from overwriting newer recognition or manual edits.

Ordering first compensates small tilt using the median text-baseline slope. Vertical whitespace divides leaves/columns, which read all of the left column before the right column. Spanning headings divide horizontal bands. Fragments within a height tolerance join left to right into rows; indentation, spacing, and short preceding rows infer paragraph boundaries. Chinese lines join directly and English receives spaces. Tables, equations, vertical text, and complex magazine layouts still need review; this is not a complete document-layout model.

When Apple Vision is selected, [OCRRegionRefinement.swift](PageFlow/OCRRegionRefinement.swift) plans bounded rereading for confidence below 0.85, close alternatives, glyph height below 28 source pixels with at least three characters, and independently detected text missing from the first pass. Nearby areas merge spatially up to 0.26 normalized height; at most six regions are processed. These are real bitmap crops, avoiding full-page downscaling behind a large ROI. Crops can be interpolated up to 2× toward a 2600-pixel width, converted to grayscale, enhanced with 1.08 contrast and mild sharpening, then recognized accurately with language correction disabled. Already-wider crops are not reduced. Interpolation does not recover absent image detail.

Alternatives must be within 0.10 confidence of the primary result. Mapped crop results share one page-wide deskew estimate. Automatic replacement requires primary confidence <0.85, overlap ≥0.65, confidence gain ≥0.12 with the new result ≥0.80, length ratio ≥0.80, identical numeric tokens, and ordered character difference ≤20% for strings of 5–512 characters. Other disagreements remain for review. A missing row needs independent text geometry, confidence ≥0.85 and no existing-row duplicate; it is stored at 0.74 confidence to request checking. Conflicting confident readings are also flagged. Regional OCR runs in the background without blocking the camera's next-page analysis.

### Headers, footers, and false-removal protection

Vision coordinates originate at the lower-left corner. Independent page numbers are removed only near the top/bottom and with normalized width <0.18. Other marginal text requires more evidence:

| Case | Evidence | Protection |
| --- | --- | --- |
| Repeated header/footer | y<0.16 or y>0.87, ≤70 characters, small or separated from the body, and normalized text present on at least two pages. | Matching words within body text remain. Large headings and ordinary body rows are retained. |
| Unique isolated label | y<0.10 or y>0.94, ≤40 characters, width≤0.55, at least six body lines, font height≤0.72 of body median, and separation≥3.5 body-line heights. | Footnote markers and adjacent small-text blocks prevent removal. |
| Original evidence | `analysis.rawText`, line coordinates, and the scan image are retained. | Compare the image and correct text when a rule misclassifies unusual material. |

Each completed OCR result refreshes repeated marginal text for the current document and reformats pages without manual edits. Old versions lack line coordinates and need explicit reprocessing. Text outside an image already cropped by an older version cannot be reconstructed by OCR.

### Complete-page duplicate and occlusion review

A new page is reviewed against only the two preceding page analyses. Both need at least 100 normalized body characters and four lines; length ratio must be ≥0.90, trigram Dice similarity ≥0.94, and ordered edit difference ≤1.5% with a maximum of 24 edits. Different Arabic-number sequences veto automatic exclusion, protecting changed amounts or identifiers in otherwise identical forms. Full-width digits are normalized; filtered page numbers do not participate.

For the recent-page fast check, the normalized eight-character opening must have similarity ≥0.75, numeric tokens must match, and both pages must contain at least 24 characters; then either body-text evidence or body-text plus visual-fingerprint evidence must also match. For the full-page rule, after the body checks at least two of three supporting signals must match: opening 36-character similarity ≥0.94; first-paragraph ending 24-character similarity ≥0.90 with ending-position differences x≤0.045 and y≤0.04; or mean-centered image fingerprint difference ≤7.5 with sufficient contrast. A matching opening/header alone, sparse text, or failed OCR cannot exclude a page.

On-device Vision hand-pose detection provides conservative occlusion evidence. Multiple confident joints must lie inside the central page region, cover sufficient area, and overlap at least three recognized lines. Fingers holding the edge, low OCR confidence, or a blank page alone do not qualify. General object occlusion, curvature, and blur are not universally detected. Suspected pages enter the recycle bin with a brief notice; automatic scanning stays enabled.

### Watermark text

Enter a watermark **phrase** in the page list to remove literal, case-insensitive matches from existing OCR text in the current job and future OCR results. Text-only PDF never embeds source images, so an image watermark from the source cannot appear as an image in the PDF.

This is not a generic image-watermark-removal algorithm. OCR can read a watermark as different characters, and it cannot reliably distinguish a watermark that matches body text. Removed text is not automatically restored. Review the Text page and PDF preview; stop filtering and re-run OCR from the source image, or correct text manually, if necessary.

Image PDFs, individual page images, and stitched images retain source appearance and **do not automatically remove image watermarks**. The app adds no watermark of its own. Text outputs continue applying the configured phrase filter.

### Local document enhancement

Page detail → Image color → Enhanced now prefers the system `CIDocumentEnhancer` for paper-background and readability improvement, with the previous contrast/brightness adjustment as a safe fallback when the filter is unavailable or produces no output. The edit creates a rebuildable page version, never replaces the complete source image, and requires no network. Curved-page flattening, finger erasure, and glare repair are not claimed as ordinary filters; see [offline continuous-scan research](docs/OFFLINE_CONTINUOUS_SCAN_RESEARCH.md).

### Recycle bin, restoration, and compatibility

Single/batch page deletion and job deletion move pages into the recycle bin, retaining JPEGs, thumbnails, OCR, original job metadata, ordering, time, and reason. Inspect items, select all or a subset, restore, or confirm permanent deletion. Removing the last job still creates an empty job. Restoring a deleted job recreates its identity, title, creation date, and watermark setting. Partial restores preserve the recorded order, and restored pages are exempt from immediate automatic rejection.

Backward decoding supplies defaults for fields missing in old indexes, including recycled items, OCR analysis, and edit flags. Upgrades do not force recognition over existing text. Delete, restore, and reorder transactions roll back in-memory changes if index commits fail. Permanent file cleanup shares a serial queue with exports, allowing queued exports to finish reading first. Recycled pages do not expire automatically and consume device storage until permanent deletion. Photos permanently deleted by older versions cannot be recovered.

### Original-layout text PDF, preview, and TXT

Finish stops automatic scanning and waits for pending saves and any required OCR. `LayoutTextExporter` creates one A4/A5 PDF page per scan, fits the recognized image aspect ratio onto the paper, and draws filtered lines at their original relative coordinates using CoreText. This is selectable, copyable text with no scan bitmap. Blank or fully filtered scans keep their page position. Analysis records the actual recognized dimensions, including orientation rescue, avoiding the wrong portrait/landscape ratio.

The previous renderer independently stretched each line to its OCR width and height, distorting glyphs and turning noisy box heights into varying type sizes. The new page-level plan first groups fragments by their median row baseline and a shared height tolerance, then clusters body heights, measures real system-font glyphs and widths, and bounds size by row spacing. Body text shares a size; limited headings use 1.30/1.65× and notes 0.82×, all at the same weight. CoreText draws native glyph proportions. Body lines share a suitable column edge and clearly centered headings remain centered. Overflow first uses at most −0.025em tracking, then reduces font size uniformly; the adjacent column is a hard boundary and edge text remains on the sheet.

TXT groups geometric rows, estimates monospaced character units for indentation, column gaps and blank lines, and separates source pages with standard form-feed `\f`. It adds no invented page headings. PDF preserves approximate positions, not exact source fonts, table rules or illustrations. TXT has no fonts or paper coordinates; use a monospaced viewer.

Line correction retains its box and exports at the same location. Free-form whole-page editing cannot reliably map text back to old boxes: it uses the current text and explicit line breaks on the corresponding page, resizing text to fit instead of exporting stale OCR. PDFKit provides an in-app preview and the share sheet opens only after Export.

[Exported PDF example](docs/examples/text-layout-preview.pdf) · [Image preview](docs/examples/text-layout-preview.png). XCTest generated this sample through the production exporter. Its bilingual body text, headings and columns were visually checked. The content is synthetic and contains no user photos; it validates rendering rather than OCR accuracy on real books.

### Cropped images, image PDF, and stitched images

Image PDF places each saved scan on a paper page, preserving illustrations and layout. Separate-image export copies JPEGs in the current page order. Stitching arranges pages vertically on a 1242-pixel-wide canvas with proportional scaling and 16-pixel gaps. Each segment is at most 14000 pixels tall, about 17.4 megapixels; longer documents produce multiple segments. ImageIO decodes source images at the needed output size instead of allocating one unbounded book-sized bitmap. This is page cropping and stacking, not curved-page unwarping or panoramic blending.

Image outputs have previews and actions to export all images or only the current image. Exports are temporary copies; closing a preview cleans the copies rather than library scans. OCR failure does not block image export. Pending storage or missing image files still produces an error.

## Three rounds: workflow and implementation

### Round 1: originals and adjustable crops

Page actions also offer 90° rotation, original color, grayscale, high-contrast monochrome and mild enhancement. Each edit renders from the retained source and recipe, avoiding cumulative recompression. Monochrome means grayscale with contrast; it is not full adaptive binarization or curved-page flattening.

The complete camera JPEG is stored separately from the green-outline result; two leaves share one source file. Saved scans still contain only the outline. **Pages → Image → Four-corner crop** loads the complete original, allowing corner adjustment and save. Coordinates use the upright image's top-left origin in 0…1. A non-intersecting convex quadrilateral and minimum area are validated again before saving. Older scans without a complete source can only edit their existing bitmap; lost borders cannot be recovered.

A crop creates a new page version at the same position and places the old version in the recycle bin. The only original is never repeatedly recompressed. The library coordinates replacement, OCR and manual-text protection as a transaction. Capture recovery manifests contain document metadata and newly acquired pages, avoiding repeated writes of an entire book's historical OCR.

### Round 2: comparison, correction, quality, and replacement scans

Page detail compares the image and text and exposes uncertain-line alternatives. Line edits retain their boxes; whole-page editing allows free-form changes. OCR request tokens reject stale results. Regional recognition covers uncertain/small text and suspected missing rows; changed signs, decimals, percentage markers and disagreements between confident readings require review.

Quality reference measures Laplacian variance (detail strength), mean brightness, dark fraction and highlight fraction on a reduced grayscale image. It suggests checking blur, darkness and glare. White paper can produce highlights and blank pages have little detail, so these indicators never automatically delete pages and do not claim general occlusion detection.

**Rescan to replace** returns to single-page capture, initially paused until the user aims and starts. Only this explicit one-page replacement flow pauses after one photo. Successful saving inserts the new page at the old position and recycles the old page; failure retains the old page. Cancel/completion restores the previous single/spread mode. Ordinary scanning remains continuous.

### Round 3: search, tags, imports, and backups

Scan jobs support title, tag and current-OCR search, excluding recycled content from normal results. Tags provide lightweight organization. **Import & Backup** accepts photos, image files and PDFs, processes them sequentially and bounds decoded size. PDF pages are rasterized at a maximum 3000-pixel side and enter the same local OCR pipeline; images honor EXIF orientation. Interactive forms, links and digital signatures are not retained. The backup stores imported scans, not the original PDF structure. Imports skip automatic duplicate/occlusion rejection. Errors are reported and successful partial imports remain available.

A single `.pageflowbackup` contains document metadata, ordering, recognized text/geometry, crop information, scans, complete source images and that document's recycled pages. The format uses JSON Lines: a metadata manifest, asset records of at most 256 KiB per chunk encoded as base64, SHA-256 integrity checks, and an end marker to detect truncation. Only the current chunk remains in memory; base64 adds roughly one third to the file size. Restore validates versions, lengths, names and checksums, remaps identifiers, and creates a new document rather than overwriting current work. Backups are not separately encrypted; the user chooses where to share them. Store a backup outside the app before uninstalling.

### Evaluation: curved books and additional formats

Planar perspective correction and gutter splitting remove surroundings and retain sequence but cannot flatten a curved book surface. The next evaluation should measure baseline curvature on thick-book samples, compare text-baseline mesh warping with learned models, and accept a method only when glyph preservation, latency and memory are adequate. DOCX requires paragraph/style reconstruction; XLSX requires reliable row/column/cell structure. Changing a text file's extension provides neither. Cloud sync also needs accounts, conflict resolution and privacy design. These are evaluated follow-up directions, not shipped features in this iteration.

</details>

<details>
<summary><strong>Module index and validation limits</strong></summary>

## Module map

| File | Responsibility |
| --- | --- |
| [ContentView.swift](PageFlow/ContentView.swift) | Main scanner UI, portrait/landscape layout, Start/Pause, Finish, and PDF preview. |
| [CameraScanner.swift](PageFlow/CameraScanner.swift) | Camera setup, live Vision analysis, orientation mapping, photo capture, perspective correction, and spread decisions. |
| [AutoCaptureGate.swift](PageFlow/AutoCaptureGate.swift) | Stability, page-turn detection, live opening-text duplicate prevention, and continuous-capture state machine. |
| [OCRProcessing.swift](PageFlow/OCRProcessing.swift) | Text orientation, tilt compensation, block/row/paragraph order, marginal text, and complete-page duplicate checks. |
| [OCRRegionRefinement.swift](PageFlow/OCRRegionRefinement.swift) | Real crop planning, coordinate mapping and geometry-supported missing-row recovery. |
| [MiniCPMOCR.swift](PageFlow/MiniCPMOCR.swift) | MiniCPM/OXR APIs, response validation, embedded OXR figures, service consent and Keychain credentials. |
| [CloudOCRViews.swift](PageFlow/CloudOCRViews.swift) | Cloud settings, document/page enhancement, document/PDF/source previews and sharing. |
| [CloudOCRExporter.swift](PageFlow/CloudOCRExporter.swift) / [cloud-preview](tools/cloud-preview) | Enhanced A4 PDF, static HTML, Markdown and JSON exports, offline tables/formulas/chemical equations and embedded figures, and browser tests. |
| [PageImageProcessor.swift](PageFlow/PageImageProcessor.swift) | Orientation normalization, continuous dark-band gutter detection, gap-free splitting, and inverse mapping to complete source images. |
| [LayoutTextExporter.swift](PageFlow/LayoutTextExporter.swift) | Baseline row grouping, page-level typography and natural glyphs, text-only PDF coordinates, TXT rows/spacing/page order, manual-edit compatibility. |
| [ImageEditProcessing.swift](PageFlow/ImageEditProcessing.swift) | Source decoding, corner validation, perspective edits. |
| [DocumentArchive.swift](PageFlow/DocumentArchive.swift) | Chunked backups, hashes, restore validation. |
| [ImportProcessing.swift](PageFlow/ImportProcessing.swift) | Bounded image decoding and PDF page imports. |
| [CropEditorView.swift](PageFlow/CropEditorView.swift) | Four-corner UI and image-quality references. |
| [LibraryManagementViews.swift](PageFlow/LibraryManagementViews.swift) | Tags, files/photos import, document backup and restore. |
| [ScanLibrary.swift](PageFlow/ScanLibrary.swift) | Jobs and local persistence, local OCR engines, cloud queue, recent-two-page duplicate review, paragraphs, watermark text, deletion/recovery and exports. |
| [PageViews.swift](PageFlow/PageViews.swift) | Scan jobs, page list, batch deletion, text review, and correction. |
| [AutoCaptureGateTests.swift](PageFlowTests/AutoCaptureGateTests.swift) | Tests for auto capture, orientation mapping, paragraphs, PDFs, job deletion, and page deletion. |
| [OCRProcessingTests.swift](PageFlowTests/OCRProcessingTests.swift) | Reading order, footnote protection, numeric differences, and Vision integration with a generated rotated page. |
| [RecycleBinTests.swift](PageFlowTests/RecycleBinTests.swift) | Legacy migration, restart/subset restoration, rollback, permanent deletion, and image exports. |
| [PageImageProcessorTests.swift](PageFlowTests/PageImageProcessorTests.swift) | Odd-width split coverage and gutter boundary handling. |
| [MiniCPMOCRTests.swift](PageFlowTests/MiniCPMOCRTests.swift) | API contracts, real Keychain storage, region consent, manual-edit protection, stale results, backup/restore, visible WebKit previews, and actual enhanced export files. |

## Validation and current limits

GitHub Actions runs `xcodebuild test` on a macOS runner, then signs, exports an IPA, and uploads to TestFlight. Build 38 passed all 143 tests: the original 125 scanning/local-OCR/export regression tests and 18 enhancement/export tests. Simulator tests use local ad-hoc signing for real Keychain access; the distribution package uses App Store signing.

GitHub Actions validates Swift compilation, simulator tests, and release configuration. It cannot replace physical-iPhone testing. Test thin and thick books, different surfaces and lighting, time from page stability to capture completion, misses, duplicates, spread splitting, gutter text, OCR errors, and complex layouts.

This iteration also checks uninterrupted page turns; the 1.5-second interval for automatic/manual capture; matching eight-character openings and fingerprints blocking same-page recapture; cross-frame turns requiring sustained structure change; changed amounts not excluded as duplicates; isolated footers versus multiline footnotes; continuous dark-band gutters versus scattered text; baseline fragments staying in one PDF row; subset restore order after restarting; image output despite OCR failure; and bounded multi-segment stitching. Tests use authored text and synthetic images, not personal book photos from the user. The workflow retains `PageFlow-test-diagnostics` logs and xcresult for 14 days to support troubleshooting from Windows.

This iteration adds checks for gravity hysteresis/manual orientation, sampling under tiny shifts, short outline loss, regional mapping and missing-row deduplication, numeric disagreements, symbol-only visual fallback, stable body size, heading levels, baseline row grouping, actual PDF glyph proportions, continuous gutters, and column boundaries. All 125 tests passed in build 28. The synthetic bilingual `PageFlow-Typography-Review.pdf` and PNG are XCTest attachments; body text, headings and columns were visually checked, and examples are saved under `docs/examples/`. Camera alignment, sustained speed, real gutters, symbol-page capture, and real-page OCR error rates still need device validation.

## Documentation rule for every iteration

README is the primary record of features, principles, and validation. Every functional iteration must update both language documents in the same commit, stating:

1. The user problem and feature change.
2. Modules, frameworks, or algorithms affected and why they were chosen.
3. Effects on continuous scanning, OCR, export, compatibility, or privacy.
4. Automated tests, GitHub build result, and physical-device checks still needed.
5. New limits, parameter changes, or incomplete plans, so planned work is never presented as shipped.

The earlier Chinese iteration record is [IMPLEMENTATION_AND_ITERATION.md](IMPLEMENTATION_AND_ITERATION.md).

</details>
