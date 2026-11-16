import CoreGraphics
import Foundation
import OnnxRuntimeBindings

struct PPOCRLineResult: Equatable, Sendable {
    let text: String
    let confidence: Float
}

enum PPOCRError: LocalizedError {
    case missingResource(String)
    case invalidVocabulary
    case invalidImage
    case invalidModel(String)
    case invalidOutput(String)

    var errorDescription: String? {
        switch self {
        case .missingResource(let path): return "Missing PP-OCR resource: \(path)"
        case .invalidVocabulary: return "Invalid PP-OCR CTC vocabulary."
        case .invalidImage: return "Cannot prepare the PP-OCR line image."
        case .invalidModel(let reason): return "Invalid PP-OCR model: \(reason)"
        case .invalidOutput(let reason): return "Invalid PP-OCR output: \(reason)"
        }
    }
}

/// Saved-page line recognition only. The caller supplies upright crops and splits long lines.
/// All session access and preprocessing are serialized, including English session creation.
final class PPOCRRecognizer: @unchecked Sendable {
    static let inputHeight = 48
    static let minimumWidth = 320
    static let maximumWidth = 1280
    static let vocabularyCount = 18_385
    private static let maximumVocabularyBytes = 4 * 1024 * 1024

    /// Both singletons are lazy; missing resources or runtime failures never trap.
    static let shared: Result<PPOCRRecognizer, Error> = Result { try PPOCRRecognizer() }
    // Keep the single ORT environment alive for the lifetime of every session.
    private static let runtimeEnvironment: Result<ORTEnv, Error> = Result { try ORTEnv(loggingLevel: .warning) }

    private struct Model {
        let session: ORTSession
        let outputName: String
    }

    struct InputTensor {
        let data: NSMutableData
        let width: Int
        let contentWidth: Int
        let contentHeight: Int

        var shape: [NSNumber] { [1, 3, NSNumber(value: PPOCRRecognizer.inputHeight), NSNumber(value: width)] }
    }

    private let lock = NSLock()
    private let environment: ORTEnv
    private let chinese: Model
    private let englishModelURL: URL
    private let decoder: PPOCRCTCDecoder
    private var english: Result<Model, Error>?

    convenience init(bundle: Bundle = .main) throws {
        func resource(_ name: String, _ ext: String) throws -> URL {
            guard let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "PPOCRv5") else {
                throw PPOCRError.missingResource("PPOCRv5/\(name).\(ext)")
            }
            return url
        }
        try self.init(chineseURL: resource("recognizer-cn", "onnx"),
                      englishURL: resource("recognizer-en", "onnx"),
                      vocabularyURL: resource("characters", "json"))
    }

    /// The directory contains recognizer-cn.onnx, recognizer-en.onnx and characters.json directly.
    convenience init(resourceDirectory: URL) throws {
        try self.init(chineseURL: resourceDirectory.appendingPathComponent("recognizer-cn.onnx"),
                      englishURL: resourceDirectory.appendingPathComponent("recognizer-en.onnx"),
                      vocabularyURL: resourceDirectory.appendingPathComponent("characters.json"))
    }

    private init(chineseURL: URL, englishURL: URL, vocabularyURL: URL) throws {
        for url in [chineseURL, englishURL, vocabularyURL] {
            var isDirectory: ObjCBool = false
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { throw PPOCRError.missingResource(url.path) }
        }
        let size = try vocabularyURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...Self.maximumVocabularyBytes).contains(size) else { throw PPOCRError.invalidVocabulary }
        decoder = try Self.makeDecoder(vocabularyData: Data(contentsOf: vocabularyURL))
        let environment = try Self.runtimeEnvironment.get()
        self.environment = environment
        chinese = try Self.makeModel(url: chineseURL, environment: environment)
        englishModelURL = englishURL
    }

    func recognize(_ image: CGImage) throws -> PPOCRLineResult {
        lock.lock()
        defer { lock.unlock() }
        return try autoreleasepool {
            let input = try Self.prepareInput(image)
            let primary = try run(input, model: chinese)
            return try Self.selectResult(chinese: primary) {
                if english == nil {
                    english = Result { try Self.makeModel(url: englishModelURL, environment: environment) }
                }
                guard let english else { throw PPOCRError.invalidModel("English session unavailable") }
                return try run(input, model: english.get())
            }
        }
    }

    private static func makeModel(url: URL, environment: ORTEnv) throws -> Model {
        let options = try ORTSessionOptions()
        try options.setIntraOpNumThreads(2)
        try options.setGraphOptimizationLevel(.all)
        let session = try ORTSession(env: environment, modelPath: url.path, sessionOptions: options)
        guard try session.inputNames() == ["x"] else { throw PPOCRError.invalidModel("Expected input x") }
        let outputs = try session.outputNames()
        guard outputs.count == 1, let output = outputs.first else {
            throw PPOCRError.invalidModel("Expected one probability output")
        }
        return Model(session: session, outputName: output)
    }

    private func run(_ input: InputTensor, model: Model) throws -> PPOCRLineResult {
        // ORTValue uses caller-owned input memory; tensorData() also returns an unowned view.
        // Drain each run separately so the Chinese output is released before the English run.
        try withExtendedLifetime(input.data) {
            try autoreleasepool {
                let value = try ORTValue(tensorData: input.data, elementType: .float, shape: input.shape)
                let outputs = try model.session.run(withInputs: ["x": value],
                                                    outputNames: Set([model.outputName]), runOptions: nil)
                guard let output = outputs[model.outputName] else {
                    throw PPOCRError.invalidOutput("Missing probability tensor")
                }
                let info = try output.tensorTypeAndShapeInfo()
                guard info.elementType == .float else { throw PPOCRError.invalidOutput("Expected Float32") }
                let data = try output.tensorData()
                guard data.length % MemoryLayout<Float>.stride == 0 else {
                    throw PPOCRError.invalidOutput("Invalid Float32 byte count")
                }
                return try withExtendedLifetime((output, data)) {
                    let values = UnsafeBufferPointer(start: data.bytes.assumingMemoryBound(to: Float.self),
                                                     count: data.length / MemoryLayout<Float>.stride)
                    return try decoder.decode(values, shape: info.shape.map(\.intValue))
                }
            }
        }
    }

    static func makeDecoder(vocabularyData: Data) throws -> PPOCRCTCDecoder {
        guard !vocabularyData.isEmpty, vocabularyData.count <= maximumVocabularyBytes,
              let characters = try? JSONDecoder().decode([String].self, from: vocabularyData),
              characters.count == vocabularyCount, characters.last == " " else {
            throw PPOCRError.invalidVocabulary
        }
        // The resource already contains blank at index 0 and space at the final index.
        return try PPOCRCTCDecoder(characters: characters)
    }

    /// No text cleanup: English spaces and all punctuation are part of the model's output.
    static func selectResult(chinese: PPOCRLineResult, english: () throws -> PPOCRLineResult) rethrows
        -> PPOCRLineResult {
        if containsCJK(chinese.text) { return chinese }
        let candidate = try english()
        // Delivery-script rule; scores from different languages are not globally calibrated.
        return candidate.confidence >= chinese.confidence ? candidate : chinese
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
                 0x20000...0x2EE5F, 0x2F800...0x2FA1F, 0x30000...0x3347F: return true
            default: return false
            }
        }
    }

    static func prepareInput(_ image: CGImage) throws -> InputTensor {
        guard image.width > 0, image.height > 0 else { throw PPOCRError.invalidImage }
        let naturalWidth = Double(inputHeight) * Double(image.width) / Double(image.height)
        let contentWidth = max(1, Int(min(Double(maximumWidth), ceil(naturalWidth))))
        let width = max(minimumWidth, contentWidth)
        // Extremely wide crops shrink in both dimensions; do not stretch the glyphs.
        let scale = min(Double(inputHeight) / Double(image.height), Double(maximumWidth) / Double(image.width))
        let scaledHeight = min(Double(inputHeight), Double(image.height) * scale)
        let contentHeight = max(1, Int(ceil(scaledHeight)))
        var rgba = [UInt8](repeating: 0, count: contentWidth * contentHeight * 4)
        let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: contentWidth, height: contentHeight,
                                          bitsPerComponent: 8, bytesPerRow: contentWidth * 4,
                                          space: colorSpace,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                              CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // Composite transparent source pixels onto paper white, before normalization.
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
            context.interpolationQuality = .high
            // Resize to integer ceil-width dimensions, as in the delivery preprocessing.
            context.draw(image, in: CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
            return true
        }
        guard rendered else { throw PPOCRError.invalidImage }
        let planeSize = inputHeight * width
        // NSMutableData(length:) initializes padding to zero in normalized space, not black.
        guard let data = NSMutableData(length: 3 * planeSize * MemoryLayout<Float>.stride) else {
            throw PPOCRError.invalidImage
        }
        let tensor = data.mutableBytes.bindMemory(to: Float.self, capacity: 3 * planeSize)
        for y in 0..<contentHeight {
            for x in 0..<contentWidth {
                let pixel = (y * contentWidth + x) * 4
                let offset = y * width + x
                tensor[offset] = (Float(rgba[pixel + 2]) / 255 - 0.5) / 0.5
                tensor[planeSize + offset] = (Float(rgba[pixel + 1]) / 255 - 0.5) / 0.5
                tensor[2 * planeSize + offset] = (Float(rgba[pixel]) / 255 - 0.5) / 0.5
            }
        }
        return InputTensor(data: data, width: width, contentWidth: contentWidth, contentHeight: contentHeight)
    }
}

struct PPOCRCTCDecoder {
    let characters: [String]

    init(characters: [String]) throws {
        guard (2...PPOCRRecognizer.vocabularyCount).contains(characters.count),
              characters.dropFirst().allSatisfy({ !$0.isEmpty }) else { throw PPOCRError.invalidVocabulary }
        self.characters = characters
    }

    func decode(_ probabilities: UnsafeBufferPointer<Float>, shape: [Int]) throws -> PPOCRLineResult {
        guard shape.count == 3, shape[0] == 1,
              (1...PPOCRRecognizer.maximumWidth).contains(shape[1]), shape[2] == characters.count,
              probabilities.count == shape[1] * shape[2] else {
            throw PPOCRError.invalidOutput("Expected [1, T, \(characters.count)] with bounded T")
        }
        var text = ""
        var previous = -1
        var confidenceSum: Double = 0
        var selectedCount = 0
        for time in 0..<shape[1] {
            let offset = time * characters.count
            var best = 0
            var score: Float = -1
            for index in characters.indices {
                let probability = probabilities[offset + index]
                guard probability.isFinite, (0...1).contains(probability) else {
                    throw PPOCRError.invalidOutput("Expected finite probabilities in [0, 1]")
                }
                if probability > score {
                    best = index
                    score = probability
                }
            }
            if best != 0 && best != previous {
                text += characters[best]
                confidenceSum += Double(score)
                selectedCount += 1
            }
            // Blank breaks repetition, so A, blank, A decodes to AA.
            previous = best
        }
        return PPOCRLineResult(text: text, confidence: selectedCount == 0 ? 0 : Float(confidenceSum / Double(selectedCount)))
    }
}
