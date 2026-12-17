import AppKit
import Foundation
import RiveRuntime
import SwiftUI

@MainActor
final class CatalogStore: ObservableObject {
    @Published private(set) var interface: Rive?
    @Published private(set) var selected: CatalogEntry?
    @Published private(set) var selectedSet = "All"
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    @Published private(set) var geometry: [String: CGFloat] = [:]
    @Published private(set) var checked: Set<String> = []
    @Published private(set) var selectionEventCount = 0
    @Published private(set) var actionCounts: [String: Int] = [:]
    @Published private(set) var lastActionMessage: String?
    @Published private(set) var previewMode = false
    @Published private(set) var webEngine = false
    @Published private(set) var preview: Rive?
    @Published private(set) var webPreviewConfig: WebPreviewConfiguration?
    @Published private(set) var previewErrorMessage: String?
    @Published private(set) var canvasSize = CGSize(width: 954, height: 800)
    @Published private(set) var isServerRunning = false
    @Published private(set) var serverURL: URL?
    private(set) var entries: [CatalogEntry] = []
    private(set) var currentRevision: String?
    private(set) var instance: ViewModelInstance?
    private(set) var details: ViewModelInstance?
    private(set) var previewInstance: ViewModelInstance?
    private(set) var rows: [(entry: CatalogEntry, instance: ViewModelInstance)] = []
    private(set) var allRows: [(entry: CatalogEntry, instance: ViewModelInstance)] = []
    private(set) var parameters: [ViewModelInstance] = []
    private(set) var sets: [(label: String, instance: ViewModelInstance)] = []
    private(set) var buttons: [String: ViewModelInstance] = [:]
    private var groups: [String: String] = [:]
    private var worker: Worker?
    private var file: RiveRuntime.File?
    private var standardPreviewWorker: Worker?
    private var gpuPreviewWorker: Worker?
    private var configuration: CatalogConfiguration?
    private var subscriptions: [Task<Void, Never>] = []
    private var previewSubscriptions: [Task<Void, Never>] = []
    private var selectionTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var operationTask: Task<Void, Never>?
    private var scrollTask: Task<Void, Never>?
    private var wheelDeltas: [String: CGFloat] = [:]
    private let localServer = CatalogLocalServer()
    private let webPreviewServer = CatalogLocalServer()
    var syncDestinationRoot: URL = CatalogOperations.defaultIOSProjectRoot
    var openURLHandler: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var copyStringHandler: (String) -> Void = {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0, forType: .string)
    }
    var confirmActionHandler: ((_ title: String, _ message: String, _ defaultCommitMessage: String?) -> String?)?
    var webPreviewCommandHandler: ((WebPreviewCommand) -> Void)?

    func load(configuration: CatalogConfiguration) async throws {
        stop()
        self.configuration = configuration
        let worker = try await Worker()
        let data = try Data(contentsOf: configuration.root
            .appendingPathComponent("CatalogInterface/build/CatalogInterface.riv"))
        let file = try await RiveRuntime.File(source: .data(data), worker: worker)
        let root = try await file.createViewModelInstance(.viewModelDefault(from: .name("MainVM")))
        let artboard = try await file.createArtboard("CatalogInterface")
        let machine = try await artboard.createStateMachine("State Machine 1", binding: root)
        self.worker = worker
        self.file = file
        instance = root
        details = root.value(of: ViewModelInstanceProperty(path: "details"))
        interface = try await Rive(file: file, artboard: artboard, stateMachine: machine)
        selected = nil
        previewMode = false
        webEngine = false
        preview = nil
        webPreviewConfig = nil
        selectedSet = "All"
        checked = []
        groups = [:]
        rows = []
        allRows = []
        parameters = []
        sets = []
        buttons = [:]
        actionCounts = [:]
        selectionEventCount = 0
        errorMessage = nil
        lastActionMessage = nil
        try await clearList("projectsList", in: root)
        if let details {
            try await clearList("parameters", in: details)
        }
        let tabCount = try await root.size(of: ListProperty(path: "setButtons"))
        for index in 0..<tabCount {
            let tab = root.value(of: ListProperty(path: "setButtons"), at: Int32(index))
            let label = try await tab.value(of: StringProperty(path: "label"))
            sets.append((label, tab))
            observe(tab, action: "set:\(label)")
        }
        for path in ["pushAllButton", "serverButton", "generateAllButton", "syncButton"] {
            let button = root.value(of: ViewModelInstanceProperty(path: path))
            buttons[path] = button
            button.setValue(of: NumberProperty(path: "buttonDimming"), to: 0)
            observe(button, action: path)
        }
        buttons["serverButton"]?.setValue(of: StringProperty(path: "buttonName"), to: "Server")
        if let details {
            for path in ["triggerButton", "previewButton", "engineButton", "updateButton", "pushButton", "linkButton"] {
                let button = details.value(of: ViewModelInstanceProperty(path: path))
                buttons[path] = button
                let prop = ["triggerButton", "previewButton", "engineButton"].contains(path) ? "dimming" : "buttonDimming"
                let initialDim: Float = path == "engineButton" ? 0 : 1
                button.setValue(of: NumberProperty(path: prop), to: initialDim)
                observe(button, action: path)
            }
            buttons["engineButton"]?.setValue(of: StringProperty(path: "buttonName"), to: "macOS")
            let modes = details.valueStream(of: BoolProperty(path: "previewMode"))
            subscriptions.append(Task { [weak self] in
                do {
                    for try await mode in modes {
                        guard !Task.isCancelled, let self else { return }
                        guard let selected, selected.hasPreview else {
                            if mode { details.setValue(of: BoolProperty(path: "previewMode"), to: false) }
                            continue
                        }
                        previewMode = mode
                        updateSourceLabels(entry: selected, preview: mode)
                        buttons["previewButton"]?.setValue(of: StringProperty(path: "buttonName"), to: mode ? "Main" : "Preview")
                        startPreviewLoad(for: selected, previewMode: mode)
                    }
                } catch { if !Task.isCancelled { self?.report(error) } }
            })
            let engines = details.valueStream(of: BoolProperty(path: "webEngine"))
            subscriptions.append(Task { [weak self] in
                do {
                    for try await isWeb in engines {
                        guard !Task.isCancelled, let self else { return }
                        guard isWeb != webEngine else { continue }
                        webEngine = isWeb
                        buttons["engineButton"]?.setValue(of: StringProperty(path: "buttonName"), to: isWeb ? "Web" : "macOS")
                        if let selected {
                            startPreviewLoad(for: selected, previewMode: previewMode)
                        }
                    }
                } catch { if !Task.isCancelled { self?.report(error) } }
            })
        }
        for suffix in ["X", "Y", "Width", "Height"] {
            let path = "list" + suffix
            let values = root.valueStream(of: NumberProperty(path: path))
            subscriptions.append(Task { [weak self] in
                do {
                    for try await value in values {
                        guard !Task.isCancelled else { return }
                        self?.geometry[path] = CGFloat(value)
                    }
                } catch { if !Task.isCancelled { self?.report(error) } }
            })
            if let details {
                let viewport = details.valueStream(of: NumberProperty(path: "viewport" + suffix))
                subscriptions.append(Task { [weak self] in
                    do {
                        for try await value in viewport {
                            guard !Task.isCancelled else { return }
                            self?.geometry["parameters" + suffix] = CGFloat(value)
                        }
                    } catch { if !Task.isCancelled { self?.report(error) } }
                })
                let screen = details.valueStream(of: NumberProperty(path: "screen" + suffix))
                subscriptions.append(Task { [weak self] in
                    do {
                        for try await value in screen {
                            guard !Task.isCancelled else { return }
                            self?.geometry["screen" + suffix] = CGFloat(value)
                        }
                    } catch { if !Task.isCancelled { self?.report(error) } }
                })
            }
        }
        machine.advance(by: 0)
        await refreshGeometry(root: root, details: details)
        let snapshot = try await CatalogBridge.load(configuration)
        currentRevision = snapshot.revision
        entries = snapshot.entries
        for entry in entries {
            let row = try await file.createViewModelInstance(.blank(from: .name("ProjectVM")))
            let joinedGroups = entry.groups.joined(separator: ";")
            groups[entry.id] = joinedGroups
            let labels: [(String, String)] = [
                ("name", entry.displayName), ("fileName", entry.src), ("artboard", entry.artboard),
                ("sizeX", entry.sizeX), ("sizeY", entry.sizeY),
                ("numberLabel", entry.animationId ?? entry.number.map { String($0) } ?? ""),
                ("versionLabel", entry.version.map { "v\($0)" } ?? "unknown"),
                ("newerVersionLabel", ""),
                ("fileSizeLabel", entry.fileSize.map { String(($0 + 512) / 1024) } ?? "missing"),
                ("group", joinedGroups),
            ]
            for (path, value) in labels { row.setValue(of: StringProperty(path: path), to: value) }
            for badge in entry.tags {
                let tag = try await file.createViewModelInstance(.blank(from: .name("TagVM")))
                tag.setValue(of: StringProperty(path: "tag"), to: badge)
                row.appendInstance(tag, to: ListProperty(path: "tagsList"))
            }
            allRows.append((entry, row))
            observe(row, action: "row:\(entry.id)", trigger: "openDetails")
            observeCheckbox(row, entry: entry)
            observeGroup(row, entry: entry)
        }
        mountRows()
        await refreshGeometry(root: root, details: details)
        if !snapshot.diagnostics.isEmpty {
            report(CatalogFailure(message: snapshot.diagnostics.map {
                "Row \($0.line), \($0.field): \($0.message)"
            }.joined(separator: "\n")))
        }
    }

    func start() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do { try await load(configuration: CatalogConfiguration.current()) }
        catch { if !Task.isCancelled { report(error) } }
    }

    private func clearList(_ path: String, in owner: ViewModelInstance) async throws {
        let list = ListProperty(path: path)
        let count = try await owner.size(of: list)
        for _ in 0..<count {
            owner.removeInstance(owner.value(of: list, at: 0), from: list)
        }
    }

    private func observe(_ model: ViewModelInstance, action: String, trigger: String = "activate") {
        let events = model.stream(of: TriggerProperty(path: trigger))
        subscriptions.append(Task { [weak self] in
            do {
                for try await _ in events {
                    guard !Task.isCancelled else { return }
                    self?.handle(action)
                }
            } catch { if !Task.isCancelled { self?.report(error) } }
        })
    }

    private func observeCheckbox(_ row: ViewModelInstance, entry: CatalogEntry) {
        let values = row.valueStream(of: BoolProperty(path: "checked"))
        subscriptions.append(Task { [weak self] in
            do {
                for try await value in values {
                    guard !Task.isCancelled, let self else { return }
                    if value { checked.insert(entry.id) } else { checked.remove(entry.id) }
                }
            } catch { if !Task.isCancelled { self?.report(error) } }
        })
    }

    private func observeGroup(_ row: ViewModelInstance, entry: CatalogEntry) {
        let values = row.valueStream(of: StringProperty(path: "group"))
        subscriptions.append(Task { [weak self] in
            do {
                for try await value in values {
                    guard !Task.isCancelled, let self else { return }
                    guard value != groups[entry.id, default: ""] else { continue }
                    groups[entry.id] = value
                    mountRows()
                }
            } catch { if !Task.isCancelled { self?.report(error) } }
        })
    }

    private func handle(_ action: String) {
        actionCounts[action, default: 0] += 1
        if action.hasPrefix("set:") {
            selectedSet = String(action.dropFirst(4))
            mountRows()
        } else if action.hasPrefix("row:") {
            let id = String(action.dropFirst(4))
            guard let entry = entries.first(where: { $0.id == id }) else {
                report(CatalogFailure(message: "The selected animation is no longer in the catalog."))
                return
            }
            selectionEventCount += 1
            select(entry)
        } else if action == "previewButton" || action == "engineButton" {
            return
        } else if action == "triggerButton" {
            guard let trigger = selected?.trigger, !trigger.isEmpty else { return }
            if webEngine {
                webPreviewCommandHandler?(.fireTrigger(name: trigger))
                lastActionMessage = "Fired trigger (Web): \(trigger)"
            } else if let previewInstance {
                previewInstance.fire(trigger: TriggerProperty(path: trigger))
                preview?.stateMachine.advance(by: 0)
                lastActionMessage = "Fired trigger: \(trigger)"
            } else {
                lastActionMessage = "Trigger requested: \(trigger) (no ViewModel bound in preview)."
            }
            NSLog("Catalog: %@", lastActionMessage ?? "")
        } else {
            runOperation(action)
        }
    }

    func saveGroups(_ newGroups: [String], for entryId: String) async throws {
        guard let configuration, let currentRevision else {
            throw CatalogFailure(message: "Catalog is not loaded yet.")
        }
        let saved = try await CatalogBridge.save(
            configuration,
            revision: currentRevision,
            edits: [CatalogEdit(id: entryId, groups: newGroups)]
        )
        self.currentRevision = saved.revision
        self.entries = saved.entries
        let updatedById = Dictionary(uniqueKeysWithValues: saved.entries.map { ($0.id, $0) })
        for index in allRows.indices {
            let id = allRows[index].entry.id
            if let fresh = updatedById[id] {
                let joined = fresh.groups.joined(separator: ";")
                groups[id] = joined
                allRows[index] = (fresh, allRows[index].instance)
                allRows[index].instance.setValue(of: StringProperty(path: "group"), to: joined)
            }
        }
        if let selected, let fresh = updatedById[selected.id] {
            self.selected = fresh
        }
        mountRows()
    }

    func runOperation(_ action: String) {
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await performOperation(action)
            } catch {
                if !Task.isCancelled { report(error) }
            }
        }
    }

    func performOperation(_ action: String) async throws {
        guard let configuration else {
            throw CatalogFailure(message: "Catalog is not loaded yet.")
        }
        errorMessage = nil
        switch action {
        case "generateAllButton":
            buttons["generateAllButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: 1)
            defer { buttons["generateAllButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: 0) }
            let output = try await CatalogOperations.generateAll(configuration)
            let summary = output.split(separator: "\n").last.map(String.init) ?? "Updated all catalog pages."
            lastActionMessage = summary
            NSLog("Catalog Update All: %@", summary)
        case "serverButton":
            if localServer.isRunning {
                localServer.stop()
                isServerRunning = false
                serverURL = nil
                buttons["serverButton"]?.setValue(of: StringProperty(path: "buttonName"), to: "Server")
                lastActionMessage = "Stopped local server."
            } else {
                let baseURL = try await localServer.start(configuration: configuration)
                isServerRunning = true
                serverURL = baseURL
                buttons["serverButton"]?.setValue(of: StringProperty(path: "buttonName"), to: "Stop Server")
                let resolved = try? CatalogOperations.resolveURLs(for: selected, root: configuration.root, serverURL: baseURL)
                let target = (resolved?.localFileExists == true ? resolved?.local : nil) ?? baseURL.appendingPathComponent("index.html")
                openURLHandler(target)
                lastActionMessage = "Server running at \(baseURL.absoluteString) — opened \(target.lastPathComponent)."
                NSLog("Catalog Server: %@", target.absoluteString)
            }
        case "updateButton":
            guard let selected else {
                throw CatalogFailure(message: "Select an animation first to update its page.")
            }
            buttons["updateButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: 1)
            defer { buttons["updateButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: selected.hidden ? 1 : 0) }
            let output = try await CatalogOperations.generatePage(configuration, pageStem: selected.pageStem)
            lastActionMessage = output.isEmpty
                ? "Generated pages/\(selected.pageStem).html (catalog index and custom sets unchanged)."
                : output
            NSLog("Catalog Update: %@", lastActionMessage ?? "")
        case "linkButton":
            guard let selected else {
                throw CatalogFailure(message: "Select an animation first to open its link.")
            }
            let resolved = try CatalogOperations.resolveURLs(
                for: selected,
                root: configuration.root,
                serverURL: localServer.baseURL
            )
            let preferredURL: URL
            if let local = resolved.local {
                guard resolved.localFileExists else {
                    throw CatalogFailure(message: "pages/\(selected.pageStem).html is not generated yet. Click Update or Update All first.")
                }
                preferredURL = local
                lastActionMessage = "Opened local URL: \(local.absoluteString) (Deployed: \(resolved.deployed.absoluteString))"
            } else {
                preferredURL = resolved.deployed
                lastActionMessage = "Copied & opened deployed URL: \(resolved.deployed.absoluteString)"
            }
            copyStringHandler(preferredURL.absoluteString)
            openURLHandler(preferredURL)
            NSLog("Catalog Link: %@", preferredURL.absoluteString)
        case "syncButton":
            let plan = try CatalogOperations.buildSyncPlan(root: configuration.root, destinationRoot: syncDestinationRoot)
            if plan.filesToCopy.isEmpty {
                let extra = plan.unreferencedInDestination.isEmpty
                    ? ""
                    : " (\(plan.unreferencedInDestination.count) extra destination .riv file(s) left untouched.)"
                lastActionMessage = "iOS sync is already up to date.\(extra)"
                return
            }
            let preview = plan.filesToCopy.prefix(12).map { "• \($0.relativePath)" }.joined(separator: "\n")
            let suffix = plan.filesToCopy.count > 12 ? "\n…and \(plan.filesToCopy.count - 12) more" : ""
            var message = "Copy \(plan.filesToCopy.count) changed file(s) to \(plan.destinationRoot.path):\n\n\(preview)\(suffix)"
            if !plan.unreferencedInDestination.isEmpty {
                message += "\n\n\(plan.unreferencedInDestination.count) extra destination .riv file(s) will NOT be deleted."
            }
            guard confirmOperation(title: "Review iOS Sync", message: message, defaultCommitMessage: nil) != nil else {
                lastActionMessage = "Sync cancelled (dry-run only)."
                return
            }
            lastActionMessage = try CatalogOperations.executeSyncPlan(plan)
        case "pushButton", "pushAllButton":
            let targetEntry = action == "pushButton" ? selected : nil
            if action == "pushButton" && targetEntry == nil {
                throw CatalogFailure(message: "Select an animation first to push its changes.")
            }
            let plan = try CatalogOperations.buildGitPushPlan(root: configuration.root, selected: targetEntry)
            if plan.scopedFiles.isEmpty {
                let skippedNote = plan.skippedUnrelated.isEmpty ? "" : " (Skipped \(plan.skippedUnrelated.count) non-scoped file(s).)"
                lastActionMessage = "No scoped catalog changes to push on \(plan.branch).\(skippedNote)"
                return
            }
            let preview = plan.scopedFiles.prefix(15).map { "• \($0)" }.joined(separator: "\n")
            let suffix = plan.scopedFiles.count > 15 ? "\n…and \(plan.scopedFiles.count - 15) more" : ""
            var message = "Branch: \(plan.branch)\nStage, commit, and push \(plan.scopedFiles.count) file(s):\n\n\(preview)\(suffix)"
            if !plan.skippedUnrelated.isEmpty {
                message += "\n\nUnrelated/excluded files NOT staged (\(plan.skippedUnrelated.count)):\n"
                    + plan.skippedUnrelated.prefix(6).map { "  - \($0)" }.joined(separator: "\n")
            }
            let defaultMsg = targetEntry.map { "Update \($0.src)" } ?? "Update catalog"
            guard let commitMsg = confirmOperation(
                title: targetEntry == nil ? "Review Git Push All" : "Review Git Push",
                message: message,
                defaultCommitMessage: defaultMsg
            ) else {
                lastActionMessage = "Git push cancelled (dry-run only)."
                return
            }
            lastActionMessage = try CatalogOperations.executeGitPushPlan(plan, commitMessage: commitMsg)
        default:
            report(CatalogFailure(message: "\(action): unsupported action."))
        }
    }

    private func confirmOperation(title: String, message: String, defaultCommitMessage: String?) -> String? {
        if let confirmActionHandler {
            return confirmActionHandler(title, message, defaultCommitMessage)
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: defaultCommitMessage == nil ? "Confirm" : "Commit & Push")
        alert.addButton(withTitle: "Cancel")
        var inputField: NSTextField?
        if let defaultCommitMessage {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            field.stringValue = defaultCommitMessage
            alert.accessoryView = field
            inputField = field
        }
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }
        return inputField?.stringValue ?? ""
    }

    private func mountRows() {
        guard let instance else { return }
        let list = ListProperty(path: "projectsList")
        for row in rows { instance.removeInstance(row.instance, from: list) }
        rows = allRows.filter {
            selectedSet == "All" || groups[$0.entry.id, default: ""].split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }.contains(selectedSet)
        }
        for row in rows { instance.appendInstance(row.instance, to: list) }
        for tab in sets { tab.instance.setValue(of: BoolProperty(path: "selected"), to: tab.label == selectedSet) }
        instance.setValue(of: NumberProperty(path: "scrollOffset"), to: 0)
        if let selected, !rows.contains(where: { $0.entry.id == selected.id }) { clearSelection() }
        interface?.stateMachine.advance(by: 0)
    }

    func select(_ entry: CatalogEntry) {
        selectionTask?.cancel()
        selected = entry
        previewMode = false
        errorMessage = nil
        for row in allRows { row.instance.setValue(of: BoolProperty(path: "selected"), to: row.entry.id == entry.id) }
        details?.setValue(of: BoolProperty(path: "previewMode"), to: false)
        details?.setValue(of: NumberProperty(path: "scrollOffset"), to: 0)
        buttons["previewButton"]?.setValue(of: StringProperty(path: "buttonName"), to: "Preview")
        buttons["triggerButton"]?.setValue(of: NumberProperty(path: "dimming"), to: entry.trigger?.isEmpty == false ? 0 : 1)
        buttons["previewButton"]?.setValue(of: NumberProperty(path: "dimming"), to: entry.hasPreview ? 0 : 1)
        buttons["updateButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: entry.hidden ? 1 : 0)
        buttons["linkButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: entry.hidden ? 1 : 0)
        buttons["pushButton"]?.setValue(of: NumberProperty(path: "buttonDimming"), to: 0)
        updateSourceLabels(entry: entry, preview: false)
        selectionTask = Task { [weak self] in
            guard let self, let file, let details else { return }
            do {
                var next: [ViewModelInstance] = []
                for parameter in entry.parameters {
                    let model: ViewModelInstance
                    switch parameter.kind {
                    case "v_bol", "bol":
                        model = try await file.createViewModelInstance(.blank(from: .name("BooleanVM")))
                        model.setValue(of: StringProperty(path: "name"), to: parameter.name)
                        model.setValue(of: BoolProperty(path: "value"), to: parameter.booleanValue)
                    case "v_num", "num":
                        model = try await file.createViewModelInstance(.blank(from: .name("NumberVM")))
                        let spec = parameter.numberSpec
                        model.setValue(of: StringProperty(path: "name"), to: parameter.name)
                        model.setValue(of: NumberProperty(path: "value"), to: spec.value)
                        model.setValue(of: NumberProperty(path: "valueMin"), to: spec.min)
                        model.setValue(of: NumberProperty(path: "valueMax"), to: spec.max)
                    case "font":
                        model = try await file.createViewModelInstance(.blank(from: .name("FileVM")))
                        let spec = parameter.fontSpec
                        model.setValue(of: StringProperty(path: "name"), to: spec.label)
                        model.setValue(of: StringProperty(path: "value"), to: spec.file)
                    case "img":
                        model = try await file.createViewModelInstance(.blank(from: .name("FileVM")))
                        model.setValue(of: StringProperty(path: "name"), to: parameter.name)
                        model.setValue(of: StringProperty(path: "value"), to: parameter.defaultValue ?? "")
                    case "enum":
                        model = try await file.createViewModelInstance(.blank(from: .name("EnumVM")))
                        model.setValue(of: StringProperty(path: "name"), to: parameter.name)
                        model.setValue(of: StringProperty(path: "value"), to: parameter.enumSpec.defaultChoice)
                    case "txt":
                        model = try await file.createViewModelInstance(.blank(from: .name("StringVM")))
                        model.setValue(of: StringProperty(path: "name"), to: parameter.name)
                        model.setValue(of: StringProperty(path: "value"), to: parameter.defaultValue ?? "")
                    default:
                        model = try await file.createViewModelInstance(.blank(from: .name("StringVM")))
                        model.setValue(of: StringProperty(path: "name"), to: parameter.name)
                        model.setValue(of: StringProperty(path: "value"), to: parameter.defaultValue ?? parameter.kind)
                    }
                    next.append(model)
                }
                for note in entry.notes {
                    let model = try await file.createViewModelInstance(.blank(from: .name("NoteVM")))
                    model.setValue(of: StringProperty(path: "name"), to: "note")
                    model.setValue(of: StringProperty(path: "value"), to: note)
                    next.append(model)
                }
                try Task.checkCancellation()
                for model in parameters { details.removeInstance(model, from: ListProperty(path: "parameters")) }
                parameters = next
                for model in next { details.appendInstance(model, to: ListProperty(path: "parameters")) }
                interface?.stateMachine.advance(by: 0)
                bindLiveParameters()
            } catch { if !Task.isCancelled { report(error) } }
        }
        startPreviewLoad(for: entry, previewMode: false)
    }

    private func startPreviewLoad(for entry: CatalogEntry, previewMode: Bool) {
        previewTask?.cancel()
        clearPreviewBindings()
        preview = nil
        previewInstance = nil
        webPreviewConfig = nil
        previewErrorMessage = nil
        guard let configuration = self.configuration else { return }

        let sibling = configuration.root.appendingPathComponent("riv/\(entry.src)_preview.riv")
        let hasSibling = previewMode && FileManager.default.fileExists(atPath: sibling.path)
        let rivRelative = hasSibling ? "riv/\(entry.src)_preview.riv" : "riv/\(entry.src).riv"

        if webEngine {
            let targetId = entry.id
            let webArtboard: String?
            if previewMode {
                webArtboard = "preview"
            } else if entry.artboardMode == "default" || entry.artboard.isEmpty {
                webArtboard = nil
            } else {
                webArtboard = entry.artboard
            }
            let webParams = entry.parameters.map { parameter in
                let font = parameter.kind == "font" ? parameter.fontSpec : nil
                let stringVal: String
                switch parameter.kind {
                case "enum": stringVal = parameter.enumSpec.defaultChoice
                case "txt", "img": stringVal = parameter.defaultValue ?? ""
                default: stringVal = parameter.defaultValue ?? ""
                }
                return WebPreviewParameter(
                    kind: parameter.kind,
                    name: parameter.name,
                    boolValue: parameter.booleanValue,
                    numberValue: Double(parameter.numberSpec.value),
                    stringValue: stringVal,
                    fontAssetLabel: font?.label,
                    fontFile: font?.file
                )
            }
            previewTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let baseURL = try await self.webPreviewServer.start(configuration: configuration)
                    try Task.checkCancellation()
                    guard self.selected?.id == targetId, self.webEngine, self.previewMode == previewMode else { return }
                    self.webPreviewConfig = WebPreviewConfiguration(
                        token: UUID(),
                        baseURL: baseURL,
                        srcRelativePath: rivRelative,
                        artboard: webArtboard,
                        stateMachine: entry.stateMachine,
                        gpu: entry.gpu,
                        isLayout: entry.sizeX == "layout" || entry.sizeY == "layout",
                        parameters: webParams,
                        trigger: entry.trigger
                    )
                    self.bindLiveParameters()
                } catch {
                    if !Task.isCancelled { self.reportPreviewError(error) }
                }
            }
            return
        }

        let targetId = entry.id
        previewTask = Task { [weak self] in
            guard let self, let configuration = self.configuration else { return }
            do {
                let rivURL = configuration.root.appendingPathComponent(rivRelative)
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: rivURL)
                }.value
                try Task.checkCancellation()

                let previewWorker = try await self.previewWorker(enableGPUCanvas: entry.gpu)
                try Task.checkCancellation()

                let previewFile = try await RiveRuntime.File(source: .data(data), worker: previewWorker)
                try Task.checkCancellation()

                let assets = (try? await previewFile.getAssets()) ?? []
                var decodedImagesByParam: [String: RiveRuntime.Image] = [:]
                for parameter in entry.parameters {
                    if parameter.kind == "font" {
                        let fontSpec = parameter.fontSpec
                        let fontURL = configuration.root.appendingPathComponent("fonts/\(fontSpec.file)")
                        if let fontData = try? Data(contentsOf: fontURL),
                           let font = try? await previewWorker.decodeFont(from: fontData) {
                            let matching = assets.filter {
                                $0.type == .font && ($0.name == fontSpec.label || $0.uniqueName == fontSpec.label)
                            }
                            if matching.isEmpty {
                                previewWorker.addGlobalFontAsset(font, name: fontSpec.label)
                            } else {
                                for asset in matching {
                                    previewWorker.addGlobalFontAsset(font, name: asset.uniqueName)
                                }
                            }
                        }
                    } else if parameter.kind == "img", let filename = parameter.defaultValue, !filename.isEmpty {
                        let imageURL = configuration.root.appendingPathComponent("img/\(filename)")
                        if let imageData = try? Data(contentsOf: imageURL),
                           let image = try? await previewWorker.decodeImage(from: imageData) {
                            decodedImagesByParam[parameter.name] = image
                            for asset in assets where asset.type == .image {
                                previewWorker.addGlobalImageAsset(image, name: asset.uniqueName)
                            }
                        }
                    }
                }
                try Task.checkCancellation()

                let artboard: Artboard
                if previewMode {
                    if let named = try? await previewFile.createArtboard("preview") {
                        artboard = named
                    } else {
                        artboard = try await previewFile.createArtboard(nil)
                    }
                } else if entry.artboardMode == "default" || entry.artboard.isEmpty {
                    artboard = try await previewFile.createArtboard(nil)
                } else if let named = try? await previewFile.createArtboard(entry.artboard) {
                    artboard = named
                } else if entry.artboardMode == "implicit" {
                    artboard = try await previewFile.createArtboard(nil)
                } else {
                    throw CatalogFailure(message: "Artboard '\(entry.artboard)' not found in \(rivURL.lastPathComponent).")
                }
                try Task.checkCancellation()

                let stateMachine: StateMachine
                if !entry.stateMachine.isEmpty,
                   let namedSM = try? await artboard.createStateMachine(entry.stateMachine) {
                    stateMachine = namedSM
                } else {
                    stateMachine = try await artboard.createStateMachine(nil)
                }
                try Task.checkCancellation()

                let vmi = try? await previewFile.createViewModelInstance(.viewModelDefault(from: .artboardDefault(artboard)))
                if let vmi {
                    for parameter in entry.parameters {
                        switch parameter.kind {
                        case "v_bol":
                            vmi.setValue(of: BoolProperty(path: parameter.name), to: parameter.booleanValue)
                        case "v_num":
                            vmi.setValue(of: NumberProperty(path: parameter.name), to: parameter.numberSpec.value)
                        case "txt":
                            vmi.setValue(of: StringProperty(path: parameter.name), to: parameter.defaultValue ?? "")
                        case "enum":
                            vmi.setValue(of: EnumProperty(path: parameter.name), to: parameter.enumSpec.defaultChoice)
                        case "img":
                            if let image = decodedImagesByParam[parameter.name] {
                                vmi.setValue(of: ImageProperty(path: parameter.name), to: image)
                            }
                        default:
                            break
                        }
                    }
                    try await stateMachine.bindViewModelInstances(main: vmi)
                }
                try Task.checkCancellation()

                guard self.selected?.id == targetId, self.previewMode == previewMode else { return }
                let fit: Fit = (entry.sizeX == "layout" && entry.sizeY == "layout")
                    ? .layout(scaleFactor: .explicit(1))
                    : .contain(alignment: .center)
                let rendered = try await Rive(
                    file: previewFile,
                    artboard: artboard,
                    stateMachine: stateMachine,
                    fit: fit
                )
                try Task.checkCancellation()
                guard self.selected?.id == targetId, self.previewMode == previewMode else { return }
                self.previewInstance = vmi
                self.preview = rendered
                self.bindLiveParameters()
            } catch {
                if !Task.isCancelled {
                    reportPreviewError(error)
                }
            }
        }
    }

    private func previewWorker(enableGPUCanvas: Bool) async throws -> Worker {
        if enableGPUCanvas {
            if let existing = gpuPreviewWorker { return existing }
            let created = try await Worker(configuration: Worker.Configuration(enableGPUCanvas: true))
            gpuPreviewWorker = created
            return created
        }
        if let existing = standardPreviewWorker { return existing }
        let created = try await Worker()
        standardPreviewWorker = created
        return created
    }

    private func clearPreviewBindings() {
        previewSubscriptions.forEach { $0.cancel() }
        previewSubscriptions = []
    }

    private func bindLiveParameters() {
        clearPreviewBindings()
        guard let selected else { return }
        guard parameters.count >= selected.parameters.count else { return }
        let vmi = previewInstance
        let isWeb = webEngine && webPreviewConfig != nil
        guard vmi != nil || isWeb else { return }
        for (index, parameter) in selected.parameters.enumerated() {
            let uiModel = parameters[index]
            switch parameter.kind {
            case "v_bol":
                let stream = uiModel.valueStream(of: BoolProperty(path: "value"))
                previewSubscriptions.append(Task { [weak self] in
                    do {
                        for try await value in stream {
                            guard !Task.isCancelled, let self else { return }
                            if self.webEngine {
                                self.webPreviewCommandHandler?(.setBool(name: parameter.name, value: value))
                            } else if let vmi, self.previewInstance === vmi {
                                vmi.setValue(of: BoolProperty(path: parameter.name), to: value)
                                self.preview?.stateMachine.advance(by: 0)
                            }
                        }
                    } catch { if !Task.isCancelled { self?.reportPreviewError(error) } }
                })
            case "v_num":
                let stream = uiModel.valueStream(of: NumberProperty(path: "value"))
                previewSubscriptions.append(Task { [weak self] in
                    do {
                        for try await value in stream {
                            guard !Task.isCancelled, let self else { return }
                            if self.webEngine {
                                self.webPreviewCommandHandler?(.setNumber(name: parameter.name, value: Double(value)))
                            } else if let vmi, self.previewInstance === vmi {
                                vmi.setValue(of: NumberProperty(path: parameter.name), to: value)
                                self.preview?.stateMachine.advance(by: 0)
                            }
                        }
                    } catch { if !Task.isCancelled { self?.reportPreviewError(error) } }
                })
            default:
                break
            }
        }
    }

    private func clearSelection() {
        selectionTask?.cancel()
        previewTask?.cancel()
        clearPreviewBindings()
        selected = nil
        previewMode = false
        preview = nil
        previewInstance = nil
        webPreviewConfig = nil
        previewErrorMessage = nil
        for row in allRows { row.instance.setValue(of: BoolProperty(path: "selected"), to: false) }
        if let details {
            for model in parameters { details.removeInstance(model, from: ListProperty(path: "parameters")) }
            details.setValue(of: StringProperty(path: "fileName"), to: rows.isEmpty ? "No animations in this group" : "Select an animation")
            details.setValue(of: StringProperty(path: "artboardLabel"), to: "artboard: -")
        }
        parameters = []
        for key in ["triggerButton", "previewButton"] { buttons[key]?.setValue(of: NumberProperty(path: "dimming"), to: 1) }
        for key in ["updateButton", "linkButton", "pushButton"] { buttons[key]?.setValue(of: NumberProperty(path: "buttonDimming"), to: 1) }
    }

    private func updateSourceLabels(entry: CatalogEntry, preview: Bool) {
        let sibling = configuration?.root.appendingPathComponent("riv/\(entry.src)_preview.riv")
        let source = preview && sibling.map({ FileManager.default.fileExists(atPath: $0.path) }) == true ? entry.src + "_preview" : entry.src
        details?.setValue(of: StringProperty(path: "fileName"), to: source)
        details?.setValue(of: StringProperty(path: "artboardLabel"), to:
            "artboard: \(preview ? "preview" : entry.artboard.isEmpty ? "(runtime default)" : entry.artboard)")
    }

    private func refreshGeometry(root: ViewModelInstance, details: ViewModelInstance?) async {
        if let w = try? await root.value(of: NumberProperty(path: "sceneWidth")),
           let h = try? await root.value(of: NumberProperty(path: "sceneHeight")),
           w > 0, h > 0 {
            canvasSize = CGSize(width: CGFloat(w), height: CGFloat(h))
        }
        for suffix in ["X", "Y", "Width", "Height"] {
            if let value = try? await root.value(of: NumberProperty(path: "list" + suffix)) {
                geometry["list" + suffix] = CGFloat(value)
            }
            if let details {
                if let viewport = try? await details.value(of: NumberProperty(path: "viewport" + suffix)) {
                    geometry["parameters" + suffix] = CGFloat(viewport)
                }
                if let screen = try? await details.value(of: NumberProperty(path: "screen" + suffix)) {
                    geometry["screen" + suffix] = CGFloat(screen)
                }
            }
        }
    }

    func rect(_ prefix: String) -> CGRect {
        CGRect(x: geometry[prefix + "X"] ?? 0, y: geometry[prefix + "Y"] ?? 0,
               width: geometry[prefix + "Width"] ?? 0, height: geometry[prefix + "Height"] ?? 0)
    }

    func scroll(by delta: CGFloat, at point: CGPoint) {
        guard let root = instance else { return }
        let isList = rect("list").contains(point)
        let owner: ViewModelInstance
        let key: String
        if isList { owner = root; key = "list" }
        else if let details, rect("parameters").contains(point) { owner = details; key = "parameters" }
        else { return }
        wheelDeltas[key, default: 0] += delta
        guard scrollTask == nil else { return }
        scrollTask = Task { [weak self] in
            guard let self else { return }
            defer { scrollTask = nil }
            do {
                while !wheelDeltas.isEmpty {
                    let deltas = wheelDeltas
                    wheelDeltas = [:]
                    for (target, amount) in deltas {
                        let model = target == "list" ? root : self.details ?? owner
                        let content = try await model.value(of: NumberProperty(path: "contentHeight"))
                        let viewport = target == "list" ? Float(rect("list").height) :
                            try await model.value(of: NumberProperty(path: "viewportHeight"))
                        let current = try await model.value(of: NumberProperty(path: "scrollOffset"))
                        try Task.checkCancellation()
                        model.setValue(of: NumberProperty(path: "scrollOffset"), to:
                            min(0, max(-max(0, content - viewport), current + Float(amount))))
                        interface?.stateMachine.advance(by: 0)
                    }
                }
            } catch { if !Task.isCancelled { report(error) } }
        }
    }

    func report(_ error: Error) {
        errorMessage = error.localizedDescription
        NSLog("Catalog: %@", error.localizedDescription)
        details?.setValue(of: StringProperty(path: "fileName"), to: "Catalog operation unavailable")
        details?.setValue(of: StringProperty(path: "artboardLabel"), to: error.localizedDescription)
    }

    func reportPreviewError(_ error: Error) {
        previewErrorMessage = error.localizedDescription
        preview = nil
        previewInstance = nil
        NSLog("Catalog Preview: %@", error.localizedDescription)
    }

    func stop() {
        operationTask?.cancel()
        selectionTask?.cancel()
        previewTask?.cancel()
        scrollTask?.cancel()
        clearPreviewBindings()
        subscriptions.forEach { $0.cancel() }
        subscriptions = []
        preview = nil
        previewInstance = nil
        webPreviewConfig = nil
        localServer.stop()
        webPreviewServer.stop()
        isServerRunning = false
        serverURL = nil
    }
}
