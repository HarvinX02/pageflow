# Bundled PP-OCRv5 recognition models

Source delivery: user-provided ppocr5_delivery.zip, dated 2026-11-13.
Chinese weights: user fine-tuned stage4 PP-OCRv5_mobile_rec.
English/general weights: official PP-OCRv5_mobile_rec baseline.
The English model retains the full multilingual character dictionary.

The original Paddle weights were converted without retraining to standard ONNX
operators. The manifest records original and converted SHA256 hashes. The
character vocabulary preserves original indices, CTC blank, and final space.

Upstream PaddleOCR: https://github.com/PaddlePaddle/PaddleOCR
Upstream code license: Apache License 2.0.
The source delivery and its training-data provenance remain the reference for
the supplied fine-tuned weights; this notice does not grant additional rights.

ONNX Runtime: https://github.com/microsoft/onnxruntime
Runtime code license: MIT, distributed by the pinned official Swift package.

These are line recognizers, not page detectors or document-structure models.
