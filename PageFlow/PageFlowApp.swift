import SwiftUI

@main
struct PageFlowApp: App {
    @StateObject private var library = ScanLibrary()

    var body: some Scene {
        WindowGroup {
            StartView()
                .environmentObject(library)
                .environmentObject(library.cloudSettings)
        }
    }
}

struct StartView: View {
    @EnvironmentObject private var library: ScanLibrary
    @State private var selectedWorkflow: ScanWorkflow?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: "doc.viewfinder")
                        .font(.system(size: 42)).foregroundStyle(.tint).padding(.top, 48)
                    Text("卷页扫描").font(.largeTitle.bold())
                    Text("选择你要做的事").font(.title3).foregroundStyle(.secondary)
                    ForEach(ScanWorkflow.allCases) { workflow in
                        Button {
                            library.openWorkflow(workflow)
                            selectedWorkflow = workflow
                        } label: {
                            HStack(spacing: 18) {
                                Image(systemName: workflow == .documentScan ? "doc.viewfinder" : "text.viewfinder")
                                    .font(.system(size: 30)).frame(width: 44)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(workflow.title).font(.title2.bold())
                                    Text(workflow == .documentScan ? "扫描、裁剪与画面增强 · Word / PDF" : "识别、校对与排版 · 保留全部功能")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                            }
                            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
                        }
                        .buttonStyle(.plain)
                    }
                }.padding(24).frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationDestination(item: $selectedWorkflow) { workflow in
                if workflow == .documentScan { FileScannerView() }
                else { ContentView() }
            }
        }
    }
}
