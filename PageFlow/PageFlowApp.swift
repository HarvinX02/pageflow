import SwiftUI

@main
struct PageFlowApp: App {
    @StateObject private var library = ScanLibrary()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(library.cloudSettings)
        }
    }
}
