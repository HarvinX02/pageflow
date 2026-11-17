import Foundation
import SwiftUI

enum LocalOCREngine: String, CaseIterable, Identifiable, Sendable {
    case ppocrV5
    case vision

    static let preferenceKey = "pageflow.ocr.localEngine.v1"
    static func selected(in defaults: UserDefaults = .standard) -> LocalOCREngine {
        LocalOCREngine(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .ppocrV5
    }
    static var current: LocalOCREngine { selected() }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ppocrV5: "PP-OCRv5 · 中文微调 / 英文通用"
        case .vision: "Apple Vision"
        }
    }
}

struct LocalOCREngineMenu: View {
    @AppStorage(LocalOCREngine.preferenceKey) private var engine = LocalOCREngine.ppocrV5.rawValue

    var body: some View {
        Menu {
            Picker("本地文字识别", selection: $engine) {
                ForEach(LocalOCREngine.allCases) { item in Text(item.title).tag(item.rawValue) }
            }
            Text("仅影响之后的识别；已有文字需主动重新识别。")
        } label: {
            Label("本地 OCR：\(LocalOCREngine(rawValue: engine) == .vision ? "Vision" : "PP-OCRv5")",
                  systemImage: "text.viewfinder")
        }
    }
}
