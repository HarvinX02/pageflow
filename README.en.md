# PageFlow

[中文](README.md)

An iPhone app for document and book-page scanning, supporting iOS 17 and later.

## Start screen

Choose **Document scanning** or **Text recognition**. The workflows keep separate tasks; existing tasks remain in Text recognition.

## Document scanning

- Detected paper receives approximately 3% padding on each side, bounded by the camera image, to help retain edge content.
- Saves and enhances the scan region without OCR, automatic page splitting, or content trimming.
- Open saved scans from the top-right corner and switch between Original preview and Image enhancement.
- Tap either image for full-screen preview, with pinch zoom, panning, and double-tap zoom.
- Manual four-corner cropping in Original preview regenerates enhancement from the retained camera original. Without manual cropping, enhancement uses the original scan region.
- Export PDF or Word (`.docx`). Word embeds one enhanced scan image per page, preserving appearance without editable text.
- PDF and Word open in a file preview first. Check the pages, then confirm export to save or share, or return to make adjustments.

Keep all four paper corners inside the camera image. An outline appears only when paper is detected. Content outside the camera image cannot be recovered.

## Text recognition

Existing features remain available:

- Single pages, two-page spreads, portrait and landscape, and continuous scanning with automatic capture when a page is stable.
- Retained camera originals, manual corner cropping, rotation, and color adjustments.
- Bundled PP-OCRv5 models for default on-device recognition, with Apple Vision available.
- Image/text comparison, line correction, paragraph reconstruction, and header, footer, and watermark-text filtering.
- Search, tags, image and PDF imports, task backup and restore, and recoverable page and task deletion.
- Text PDFs, scanned-image PDFs, TXT, individual images, and stitched-image exports.

## Optional cloud recognition

Text recognition offers MiniCPM and SoMark OXR for tables, formulas, reading order, and figures. Cloud results remain separate from local text and manual corrections.

MiniCPM requires an API key for the selected endpoint. OXR offers a free preview without a key. Both require explicit upload consent; availability depends on network conditions, quotas, and the provider.

Enhanced results support PDF preview and sharing, plus static HTML, Markdown, and JSON export. External Markdown viewers need suitable table and formula support.

## Privacy and scanning tips

Capture, default OCR, and duplicate-page decisions run on-device. Cloud uploads are disabled by default and require consent. API keys stay in the device Keychain and are excluded from backups. Revoking consent cancels pending local requests but cannot recall data already sent to a service.

Keep paper flat and evenly lit, avoiding glare and finger obstruction. Enhancement cannot recover uncaptured content. Review recognized text before export. Image-based Word preserves appearance; use Text recognition when you need text to edit.
