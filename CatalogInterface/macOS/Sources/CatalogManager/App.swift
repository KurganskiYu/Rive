import AppKit
import RiveRuntime
import SwiftUI

final class CatalogAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct CatalogManagerApp: App {
    @NSApplicationDelegateAdaptor(CatalogAppDelegate.self) private var appDelegate
    @StateObject private var store = CatalogStore()

    var body: some Scene {
        WindowGroup("Rive Catalog") {
            CatalogView(store: store)
                .frame(minWidth: 700, minHeight: 600)
                .task { await store.start() }
                .onDisappear { store.stop() }
        }
        .defaultSize(width: 954, height: 800)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

struct CatalogView: View {
    @ObservedObject var store: CatalogStore

    var body: some View {
        CatalogSurfaceRepresentable(store: store)
    }
}
