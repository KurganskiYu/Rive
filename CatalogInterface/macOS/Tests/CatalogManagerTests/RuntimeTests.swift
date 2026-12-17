import AppKit
import RiveRuntime
import SwiftUI
import XCTest
@testable import CatalogManager

final class RuntimeTests: XCTestCase {
    private var configuration: CatalogConfiguration {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return CatalogConfiguration(root: root, python: URL(fileURLWithPath: "/usr/bin/python3"))
    }

    @MainActor
    func testAuthoredSceneRowsTagsAndSelectedParameters() async throws {
        let store = CatalogStore()
        defer { store.stop() }
        let snapshot = try await CatalogBridge.load(configuration)
        try await store.load(configuration: configuration)
        XCTAssertGreaterThanOrEqual(store.rows.count, 118)
        XCTAssertEqual(store.rows.count, snapshot.entries.count)
        XCTAssertEqual(store.sets.map(\.label), ["All", "Welltory", "Personal", "Crew Mingle"])
        let root = try XCTUnwrap(store.instance)
        let count = try await root.size(of: ListProperty(path: "projectsList"))
        XCTAssertEqual(count, store.entries.count)
        let details = try XCTUnwrap(store.details)
        let initialParams = try await details.size(of: ListProperty(path: "parameters"))
        XCTAssertEqual(initialParams, 0)
        for row in store.rows {
            let tags = try await row.instance.size(of: ListProperty(path: "tagsList"))
            XCTAssertEqual(tags, row.entry.tags.count)
            for index in 0..<tags {
                let tag = row.instance.value(of: ListProperty(path: "tagsList"), at: Int32(index))
                let value = try await tag.value(of: StringProperty(path: "tag"))
                XCTAssertEqual(value, row.entry.tags[index])
                XCTAssertEqual(value.count, 1)
            }
        }
        let entry = try XCTUnwrap(store.entries.first {
            $0.parameters.contains(where: { $0.kind == "v_num" }) &&
            $0.parameters.contains(where: { $0.kind == "v_bol" }) &&
            $0.parameters.contains(where: { $0.kind == "txt" })
        } ?? store.entries.first { !$0.parameters.isEmpty })
        store.select(entry)
        try await waitUntil { store.parameters.count == entry.parameters.count + entry.notes.count }
        let source = try await details.value(of: StringProperty(path: "fileName"))
        XCTAssertEqual(source, entry.src)
        let label = try await details.value(of: StringProperty(path: "artboardLabel"))
        XCTAssertEqual(label, "artboard: \(entry.artboard.isEmpty ? "(runtime default)" : entry.artboard)")
        for (index, parameter) in entry.parameters.enumerated() {
            let model = store.parameters[index]
            let name = try await model.value(of: StringProperty(path: "name"))
            switch parameter.kind {
            case "v_bol", "bol":
                XCTAssertEqual(name, parameter.name)
                let value = try await model.value(of: BoolProperty(path: "value"))
                XCTAssertEqual(value, parameter.booleanValue)
            case "v_num", "num":
                XCTAssertEqual(name, parameter.name)
                let spec = parameter.numberSpec
                let value = try await model.value(of: NumberProperty(path: "value"))
                let minVal = try await model.value(of: NumberProperty(path: "valueMin"))
                let maxVal = try await model.value(of: NumberProperty(path: "valueMax"))
                XCTAssertEqual(value, spec.value, accuracy: 0.01)
                XCTAssertEqual(minVal, spec.min, accuracy: 0.01)
                XCTAssertEqual(maxVal, spec.max, accuracy: 0.01)
            case "font":
                let spec = parameter.fontSpec
                XCTAssertEqual(name, spec.label)
                let value = try await model.value(of: StringProperty(path: "value"))
                XCTAssertEqual(value, spec.file)
            case "enum":
                XCTAssertEqual(name, parameter.name)
                let value = try await model.value(of: StringProperty(path: "value"))
                XCTAssertEqual(value, parameter.enumSpec.defaultChoice)
            default:
                XCTAssertEqual(name, parameter.name)
                let value = try await model.value(of: StringProperty(path: "value"))
                XCTAssertEqual(value, parameter.defaultValue ?? parameter.kind)
            }
        }
        for (offset, note) in entry.notes.enumerated() {
            let model = store.parameters[entry.parameters.count + offset]
            let name = try await model.value(of: StringProperty(path: "name"))
            let value = try await model.value(of: StringProperty(path: "value"))
            XCTAssertEqual(name, "note")
            XCTAssertEqual(value, note)
        }
        let last = try XCTUnwrap(store.entries.last)
        store.select(entry)
        store.select(last)
        try await waitUntil { store.parameters.count == last.parameters.count + last.notes.count }
        let finalSource = try await details.value(of: StringProperty(path: "fileName"))
        XCTAssertEqual(finalSource, last.src)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testOriginalRowGesturesAndIndependentCheckboxes() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        let x = store.rect("list").minX
        let y = 800 - store.rect("list").minY - 12
        try click(surface.interfaceView, window: window, x: x + 120, y: y)
        try await waitUntil { store.selected?.id == store.entries[0].id }
        try click(surface.interfaceView, window: window, x: x + 120, y: y - 28)
        try await waitUntil { store.selected?.id == store.entries[1].id }
        try click(surface.interfaceView, window: window, x: x + 10, y: y)
        try await waitUntil { store.checked.contains(store.entries[0].id) }
        XCTAssertEqual(store.selected?.id, store.entries[1].id)
        XCTAssertEqual(store.selectionEventCount, 2)
    }

    @MainActor
    func testExtractedSetTabsAndManualGroupBinding() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        let row = try XCTUnwrap(store.allRows.first)
        row.instance.setValue(of: StringProperty(path: "group"), to: "Welltory;Personal")
        try await Task.sleep(nanoseconds: 100_000_000)
        try click(surface.interfaceView, window: window, x: 150, y: 758)
        try await waitUntil { store.selectedSet == "Welltory" && store.rows.count == 1 }
        XCTAssertEqual(store.rows.first?.entry.id, row.entry.id)
        try click(surface.interfaceView, window: window, x: 255, y: 758)
        try await waitUntil { store.selectedSet == "Personal" && store.rows.count == 1 }
        try click(surface.interfaceView, window: window, x: 380, y: 758)
        try await waitUntil { store.selectedSet == "Crew Mingle" && store.rows.isEmpty }
        try click(surface.interfaceView, window: window, x: 74, y: 758)
        try await waitUntil { store.selectedSet == "All" && store.rows.count == store.entries.count }
        XCTAssertEqual(store.allRows.first?.instance, row.instance)
        XCTAssertEqual(store.actionCounts["set:Welltory"], 1)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testPreparedNestedButtonPressAndActionBinding() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        var openedURLs: [URL] = []
        var copiedStrings: [String] = []
        store.openURLHandler = { openedURLs.append($0) }
        store.copyStringHandler = { copiedStrings.append($0) }

        let button = try XCTUnwrap(store.buttons["serverButton"])
        try mouse(surface.interfaceView, window: window, type: .leftMouseDown, x: 230, y: 40)
        try await Task.sleep(nanoseconds: 50_000_000)
        let pressed = try await button.value(of: BoolProperty(path: "pressed"))
        XCTAssertTrue(pressed)
        try mouse(surface.interfaceView, window: window, type: .leftMouseUp, x: 230, y: 40)
        try await waitUntil { store.actionCounts["serverButton"] == 1 && store.isServerRunning }
        var released = true
        for _ in 0..<40 {
            released = !(try await button.value(of: BoolProperty(path: "pressed")))
            if released { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(released)
        XCTAssertNil(store.errorMessage)
        let url = try XCTUnwrap(openedURLs.first)
        XCTAssertEqual(url.host, "127.0.0.1")
        let (_, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        let visibleEntry = try XCTUnwrap(store.entries.first { !$0.hidden })
        store.select(visibleEntry)
        try await waitUntil { store.selected?.id == visibleEntry.id }
        try await store.performOperation("linkButton")
        XCTAssertEqual(openedURLs.last?.lastPathComponent, "\(visibleEntry.pageStem).html")
        XCTAssertEqual(openedURLs.last?.host, "127.0.0.1")
        XCTAssertEqual(copiedStrings.last, openedURLs.last?.absoluteString)

        try await store.performOperation("serverButton")
        XCTAssertFalse(store.isServerRunning)
        try await store.performOperation("linkButton")
        XCTAssertEqual(openedURLs.last?.host, "kurganskiyu.github.io")
        XCTAssertEqual(openedURLs.last?.lastPathComponent, "\(visibleEntry.pageStem).html")
    }

    @MainActor
    func testPreparedTriggerAndMainPreviewButtons() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        let entry = try XCTUnwrap(store.entries.first { $0.hasPreview && $0.trigger?.isEmpty == false })
        store.select(entry)
        try await waitUntil { store.parameters.count == entry.parameters.count + entry.notes.count && store.preview != nil }
        let mainRive = try XCTUnwrap(store.preview)
        try click(surface.interfaceView, window: window, x: 890, y: 327)
        try await waitUntil { store.previewMode && store.preview != nil && store.preview !== mainRive }
        let details = try XCTUnwrap(store.details)
        let artboard = try await details.value(of: StringProperty(path: "artboardLabel"))
        XCTAssertEqual(artboard, "artboard: preview")
        let preview = try XCTUnwrap(store.buttons["previewButton"])
        let buttonLabel = try await preview.value(of: StringProperty(path: "buttonName"))
        XCTAssertEqual(buttonLabel, "Main")
        try click(surface.interfaceView, window: window, x: 890, y: 327)
        try await waitUntil { !store.previewMode && store.preview != nil }
        try click(surface.interfaceView, window: window, x: 895, y: 355)
        try await waitUntil { store.actionCounts["triggerButton"] == 1 }
        XCTAssertTrue(store.lastActionMessage?.contains(entry.trigger ?? "") == true)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.previewErrorMessage)
    }

    @MainActor
    func testEngineToggleButtonSwitchesBetweenMacOSAndWeb() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        let engineBtn = try XCTUnwrap(store.buttons["engineButton"])
        let initialName = try await engineBtn.value(of: StringProperty(path: "buttonName"))
        XCTAssertEqual(initialName, "macOS")
        XCTAssertFalse(store.webEngine)

        let entry = try XCTUnwrap(store.entries.first)
        store.select(entry)
        try await waitUntil { store.preview != nil }
        surface.synchronize()
        XCTAssertFalse(surface.previewView.isHidden)
        XCTAssertTrue(surface.webPreviewView.isHidden)

        // Click EngineButton under PreviewButton to switch to Web engine.
        try click(surface.interfaceView, window: window, x: 890, y: 300)
        try await waitUntil { store.webEngine && store.webPreviewConfig != nil }
        let webName = try await engineBtn.value(of: StringProperty(path: "buttonName"))
        XCTAssertEqual(webName, "Web")
        surface.synchronize()
        XCTAssertTrue(surface.previewView.isHidden)
        XCTAssertFalse(surface.webPreviewView.isHidden)
        XCTAssertEqual(surface.webPreviewView.frame, surface.previewView.frame)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertNil(store.previewErrorMessage)

        // Click again to switch back to macOS engine.
        try click(surface.interfaceView, window: window, x: 890, y: 300)
        try await waitUntil { !store.webEngine && store.preview != nil }
        let macName = try await engineBtn.value(of: StringProperty(path: "buttonName"))
        XCTAssertEqual(macName, "macOS")
        surface.synchronize()
        XCTAssertFalse(surface.previewView.isHidden)
        XCTAssertTrue(surface.webPreviewView.isHidden)
    }

    @MainActor
    func testPreviewSlotPositioningResizingAndLiveParameterBinding() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        XCTAssertTrue(surface.previewView.isHidden)

        let entry = try XCTUnwrap(store.entries.first {
            $0.parameters.contains(where: { $0.kind == "v_bol" }) &&
            $0.parameters.contains(where: { $0.kind == "v_num" })
        })
        store.select(entry)
        try await waitUntil {
            store.parameters.count == entry.parameters.count + entry.notes.count &&
            store.preview != nil &&
            store.previewInstance != nil
        }
        XCTAssertNil(store.previewErrorMessage)

        surface.synchronize()
        surface.layoutSubtreeIfNeeded()
        XCTAssertFalse(surface.previewView.isHidden)
        XCTAssertEqual(surface.previewView.frame.minX, 630, accuracy: 1)
        XCTAssertEqual(surface.previewView.frame.minY, 800 - 28 - 400, accuracy: 1)
        XCTAssertEqual(surface.previewView.frame.width, 296, accuracy: 1)
        XCTAssertEqual(surface.previewView.frame.height, 400, accuracy: 1)

        // Resizing scales the preview overlay identically to CatalogSurface's contain-fit transform.
        surface.frame = NSRect(x: 0, y: 0, width: 1908, height: 1600)
        surface.layoutSubtreeIfNeeded()
        XCTAssertEqual(surface.previewView.frame.minX, 1260, accuracy: 2)
        XCTAssertEqual(surface.previewView.frame.width, 592, accuracy: 2)
        XCTAssertEqual(surface.previewView.frame.height, 800, accuracy: 2)

        // Live parameter changes propagate from DetailsVM parameter items to the preview ViewModelInstance.
        if let bolIndex = entry.parameters.firstIndex(where: { $0.kind == "v_bol" }) {
            let uiBool = store.parameters[bolIndex]
            let previewVMI = try XCTUnwrap(store.previewInstance)
            let paramName = entry.parameters[bolIndex].name
            let initial = entry.parameters[bolIndex].booleanValue
            uiBool.setValue(of: BoolProperty(path: "value"), to: !initial)
            try await waitUntil {
                (try? await previewVMI.value(of: BoolProperty(path: paramName))) == !initial
            }
        }
        if let numIndex = entry.parameters.firstIndex(where: { $0.kind == "v_num" }) {
            let uiNum = store.parameters[numIndex]
            let previewVMI = try XCTUnwrap(store.previewInstance)
            let paramName = entry.parameters[numIndex].name
            let target = entry.parameters[numIndex].numberSpec.min
            uiNum.setValue(of: NumberProperty(path: "value"), to: target)
            try await waitUntil {
                guard let current = try? await previewVMI.value(of: NumberProperty(path: paramName)) else { return false }
                return abs(current - target) < 0.05
            }
        }

        // Rapid selection cancels stale loads and lands cleanly on the final entry.
        let first = store.entries[0]
        let second = store.entries[1]
        let last = try XCTUnwrap(store.entries.last)
        store.select(first)
        store.select(second)
        store.select(last)
        try await waitUntil { store.selected?.id == last.id && store.preview != nil }
        XCTAssertNil(store.previewErrorMessage)

        // SwiftUI-hosted CatalogView populates screen geometry and positions previewView on load/select.
        let hostStore = CatalogStore()
        defer { hostStore.stop() }
        let hosting = NSHostingView(rootView: CatalogView(store: hostStore))
        let hostWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 954, height: 800),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
        hostWindow.isReleasedWhenClosed = false
        hostWindow.contentView = hosting
        hostWindow.orderFront(nil)
        defer { hostWindow.close() }
        try await hostStore.load(configuration: configuration)
        hostStore.select(hostStore.entries[0])
        try await waitUntil { hostStore.preview != nil }
        try await Task.sleep(nanoseconds: 100_000_000)
        hosting.layoutSubtreeIfNeeded()
        func findSurface(_ view: NSView) -> CatalogSurface? {
            if let s = view as? CatalogSurface { return s }
            for sub in view.subviews { if let s = findSurface(sub) { return s } }
            return nil
        }
        let hostedSurface = try XCTUnwrap(findSurface(hosting))
        XCTAssertFalse(hostedSurface.previewView.isHidden)
        XCTAssertEqual(hostedSurface.previewView.frame.minX, 630, accuracy: 1)
        XCTAssertEqual(hostedSurface.previewView.frame.width, 296, accuracy: 1)
        XCTAssertEqual(hostedSurface.previewView.frame.height, 400, accuracy: 1)
    }

    @MainActor
    func testDeferredPreviewSlotReportsOriginalRootCoordinates() async throws {
        let (store, _, window) = try await mounted()
        defer { window.close(); store.stop() }
        let details = try XCTUnwrap(store.details)
        for (path, expected) in [("screenX", Float(630)), ("screenY", 28),
                                 ("screenWidth", 296), ("screenHeight", 400)] {
            let value = try await details.value(of: NumberProperty(path: path))
            XCTAssertEqual(value, expected, accuracy: 1)
        }
        XCTAssertGreaterThan(store.rect("parameters").height, 0)
        XCTAssertGreaterThan(store.rect("parameters").minY, 480)
    }

    @MainActor
    func testRiveScrollAndLastRowSelection() async throws {
        let (store, surface, window) = try await mounted()
        defer { window.close(); store.stop() }
        let viewport = store.rect("list")
        XCTAssertEqual(viewport.minX, 16, accuracy: 1)
        XCTAssertEqual(viewport.minY, 85, accuracy: 1)
        XCTAssertEqual(viewport.width, 578, accuracy: 1)
        let root = try XCTUnwrap(store.instance)
        let extent = try await root.value(of: NumberProperty(path: "contentHeight"))
        XCTAssertGreaterThan(CGFloat(extent), viewport.height * 4)
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                         wheelCount: 1, wheel1: -100_000, wheel2: 0, wheel3: 0))
        let screen = try XCTUnwrap(NSScreen.main)
        event.location = CGPoint(x: viewport.midX, y: screen.frame.maxY - (800 - viewport.midY))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        surface.interfaceView.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        try await Task.sleep(nanoseconds: 150_000_000)
        let offset = try await root.value(of: NumberProperty(path: "scrollOffset"))
        XCTAssertEqual(CGFloat(offset), -(CGFloat(extent) - viewport.height), accuracy: 1)
        try click(surface.interfaceView, window: window, x: viewport.minX + 120, y: 800 - viewport.maxY + 40)
        try await waitUntil { store.selected?.id == store.entries.last?.id }
        XCTAssertEqual(store.rows.count, store.entries.count)
    }

    @MainActor
    func testStandaloneExecutableOpensWindow() async throws {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("CatalogManager")
        process.currentDirectoryURL = configuration.root
        process.arguments = ["--root", configuration.root.path, "--python", configuration.python.path]
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "DYLD_FRAMEWORK_PATH")
        environment.removeValue(forKey: "DYLD_LIBRARY_PATH")
        process.environment = environment
        let logs = Pipe()
        process.standardOutput = logs
        process.standardError = logs
        try process.run()
        defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
        var visible = false
        for _ in 0..<100 {
            guard process.isRunning else { break }
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            visible = windows.contains { $0[kCGWindowOwnerPID as String] as? Int == Int(process.processIdentifier) && $0[kCGWindowLayer as String] as? Int == 0 }
            if visible { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        if !visible {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            XCTFail("No standalone app window: \(String(decoding: logs.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
        }
    }

    @MainActor
    private func mounted() async throws -> (CatalogStore, CatalogSurface, NSWindow) {
        _ = NSApplication.shared
        let store = CatalogStore()
        try await store.load(configuration: configuration)
        let surface = CatalogSurface(store: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 954, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        window.orderFront(nil)
        try await waitUntil { !surface.interfaceView.subviews.isEmpty && store.rect("list").width > 0 }
        surface.layoutSubtreeIfNeeded()
        store.interface?.stateMachine.advance(by: 0)
        try await Task.sleep(nanoseconds: 100_000_000)
        return (store, surface, window)
    }

    @MainActor
    private func click(_ view: RiveUIView, window: NSWindow, x: CGFloat, y: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { try mouse(view, window: window, type: type, x: x, y: y) }
    }

    @MainActor
    private func mouse(_ view: RiveUIView, window: NSWindow, type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
    }

    @MainActor
    private func waitUntil(_ predicate: () async -> Bool) async throws {
        for _ in 0..<300 {
            if await predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw CatalogFailure(message: "The authored Rive interaction was not received within three seconds.")
    }
}
