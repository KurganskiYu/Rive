import AppKit
import Foundation

struct SyncPlan: Sendable {
    let destinationRoot: URL
    let filesToCopy: [(source: URL, destination: URL, relativePath: String)]
    let unreferencedInDestination: [String]
}

struct GitPushPlan: Sendable {
    let root: URL
    let branch: String
    let scopedFiles: [String]
    let skippedUnrelated: [String]
}

@MainActor
final class CatalogLocalServer {
    private var process: Process?
    private(set) var port: Int?

    var isRunning: Bool {
        process?.isRunning == true && port != nil
    }

    var baseURL: URL? {
        guard isRunning, let port else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/")
    }

    func start(configuration: CatalogConfiguration) async throws -> URL {
        if let existing = baseURL {
            return existing
        }
        stop()

        let script = """
        import functools, http.server, sys
        class QuietHandler(http.server.SimpleHTTPRequestHandler):
            def log_message(self, format, *args):
                pass
        handler = functools.partial(QuietHandler, directory=sys.argv[1])
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        print(server.server_port, flush=True)
        server.serve_forever()
        """
        let process = Process()
        process.executableURL = configuration.python
        process.currentDirectoryURL = configuration.root
        process.arguments = ["-B", "-u", "-c", script, configuration.root.path]

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        try process.run()
        self.process = process

        let portValue: Int = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let handle = output.fileHandleForReading
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        let errText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        continuation.resume(throwing: CatalogFailure(
                            message: errText.isEmpty ? "Local server exited before binding a port." : errText
                        ))
                        return
                    }
                    buffer.append(chunk)
                    if let newline = buffer.firstIndex(of: 0x0A),
                       let line = String(data: buffer[..<newline], encoding: .utf8)?
                           .trimmingCharacters(in: .whitespacesAndNewlines),
                       let parsed = Int(line), parsed > 0 {
                        continuation.resume(returning: parsed)
                        return
                    }
                }
            }
        }
        self.port = portValue
        guard let url = baseURL else {
            stop()
            throw CatalogFailure(message: "Failed to resolve local server URL.")
        }
        return url
    }

    func stop() {
        if let process, process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        process = nil
        port = nil
    }
}

enum CatalogOperations {
    static let defaultIOSProjectRoot = URL(
        fileURLWithPath: "/Users/yuri/Library/CloudStorage/Dropbox/Settings/Rive_iOs/RiveTestApp/RiveTestApp"
    )
    static let defaultDeployedBaseURL = URL(string: "https://kurganskiyu.github.io/Rive/")!

    static func generateAll(_ configuration: CatalogConfiguration) async throws -> String {
        try await runPython(configuration, arguments: [
            configuration.root.appendingPathComponent("_generate_html.py").path,
            "--no-copy",
        ])
    }

    static func generatePage(_ configuration: CatalogConfiguration, pageStem: String) async throws -> String {
        try await runPython(configuration, arguments: [
            configuration.root.appendingPathComponent("_generate_html.py").path,
            "--no-copy",
            "--page",
            pageStem,
        ])
    }

    static func deployedBaseURL(root: URL) -> URL {
        guard let output = try? runGit(root: root, arguments: ["remote", "get-url", "origin"]),
              let parsed = parseGitHubPagesBaseURL(remoteURL: output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return defaultDeployedBaseURL
        }
        return parsed
    }

    static func parseGitHubPagesBaseURL(remoteURL: String) -> URL? {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let pathPart: String
        if trimmed.hasPrefix("https://github.com/") {
            pathPart = String(trimmed.dropFirst("https://github.com/".count))
        } else if trimmed.hasPrefix("git@github.com:") {
            pathPart = String(trimmed.dropFirst("git@github.com:".count))
        } else {
            return nil
        }
        let cleaned = pathPart.hasSuffix(".git") ? String(pathPart.dropLast(4)) : pathPart
        let parts = cleaned.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        let owner = parts[0].lowercased()
        let repo = parts[1]
        return URL(string: "https://\(owner).github.io/\(repo)/")
    }

    static func resolveURLs(
        for entry: CatalogEntry?,
        root: URL,
        serverURL: URL?
    ) throws -> (local: URL?, deployed: URL, localFileExists: Bool) {
        let deployedBase = deployedBaseURL(root: root)
        guard let entry else {
            let local = serverURL?.appendingPathComponent("index.html")
            let deployed = deployedBase.appendingPathComponent("index.html")
            let exists = FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path)
            return (local, deployed, exists)
        }
        if entry.hidden {
            throw CatalogFailure(
                message: "\(entry.src) is hidden from main pages/ (available only in custom sets)."
            )
        }
        let fileName = "\(entry.pageStem).html"
        let localFile = root.appendingPathComponent("pages").appendingPathComponent(fileName)
        let exists = FileManager.default.fileExists(atPath: localFile.path)
        let local = serverURL?.appendingPathComponent("pages").appendingPathComponent(fileName)
        let deployed = deployedBase.appendingPathComponent("pages").appendingPathComponent(fileName)
        return (local, deployed, exists)
    }

    static func buildSyncPlan(root: URL, destinationRoot: URL) throws -> SyncPlan {
        let fm = FileManager.default
        guard fm.fileExists(atPath: destinationRoot.path) else {
            throw CatalogFailure(message: "Sync destination not found: \(destinationRoot.path)")
        }
        let sourceCSV = root.appendingPathComponent("_anim_list.csv")
        let destCSV = destinationRoot.appendingPathComponent("_anim_list.csv")
        var filesToCopy: [(source: URL, destination: URL, relativePath: String)] = []
        if fm.fileExists(atPath: sourceCSV.path) {
            let srcData = try? Data(contentsOf: sourceCSV)
            let dstData = try? Data(contentsOf: destCSV)
            if srcData != dstData {
                filesToCopy.append((sourceCSV, destCSV, "_anim_list.csv"))
            }
        }
        let sourceRivDir = root.appendingPathComponent("riv")
        let destRivDir = destinationRoot.appendingPathComponent("riv")
        let sourceFiles = (try? fm.contentsOfDirectory(at: sourceRivDir, includingPropertiesForKeys: nil)) ?? []
        var sourceNames: Set<String> = []
        for srcURL in sourceFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard srcURL.pathExtension.lowercased() == "riv" else { continue }
            sourceNames.insert(srcURL.lastPathComponent)
            let dstURL = destRivDir.appendingPathComponent(srcURL.lastPathComponent)
            let srcData = try? Data(contentsOf: srcURL)
            let dstData = try? Data(contentsOf: dstURL)
            if srcData != dstData {
                filesToCopy.append((srcURL, dstURL, "riv/\(srcURL.lastPathComponent)"))
            }
        }
        let destFiles = (try? fm.contentsOfDirectory(at: destRivDir, includingPropertiesForKeys: nil)) ?? []
        let unreferenced = destFiles
            .filter { $0.pathExtension.lowercased() == "riv" && !sourceNames.contains($0.lastPathComponent) }
            .map(\.lastPathComponent)
            .sorted()
        return SyncPlan(
            destinationRoot: destinationRoot,
            filesToCopy: filesToCopy,
            unreferencedInDestination: unreferenced
        )
    }

    static func executeSyncPlan(_ plan: SyncPlan) throws -> String {
        let fm = FileManager.default
        let destRivDir = plan.destinationRoot.appendingPathComponent("riv")
        try fm.createDirectory(at: destRivDir, withIntermediateDirectories: true)
        for item in plan.filesToCopy {
            let data = try Data(contentsOf: item.source)
            let tempURL = item.destination.deletingLastPathComponent()
                .appendingPathComponent(".tmp-\(UUID().uuidString)-\(item.destination.lastPathComponent)")
            try data.write(to: tempURL, options: .atomic)
            if fm.fileExists(atPath: item.destination.path) {
                _ = try fm.replaceItemAt(item.destination, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: item.destination)
            }
        }
        var summary = "Synced \(plan.filesToCopy.count) file(s) to \(plan.destinationRoot.lastPathComponent)."
        if !plan.unreferencedInDestination.isEmpty {
            summary += " Left \(plan.unreferencedInDestination.count) extra destination .riv file(s) untouched."
        }
        return summary
    }

    static func buildGitPushPlan(root: URL, selected: CatalogEntry?) throws -> GitPushPlan {
        let branch: String
        if let head = try? runGit(root: root, arguments: ["rev-parse", "--abbrev-ref", "HEAD"]) {
            branch = head.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            branch = try runGit(root: root, arguments: ["symbolic-ref", "--short", "HEAD"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let status = try runGit(root: root, arguments: ["status", "--porcelain=v1", "-z", "-uall"])
        let rawEntries = status.split(separator: "\0").map(String.init)
        var changedPaths: [String] = []
        var idx = 0
        while idx < rawEntries.count {
            let record = rawEntries[idx]
            idx += 1
            guard record.count >= 4 else { continue }
            let code = String(record.prefix(2))
            let path = String(record.dropFirst(3))
            changedPaths.append(path)
            if code.contains("R") || code.contains("C") {
                if idx < rawEntries.count { idx += 1 }
            }
        }

        let catalogTables: Set<String> = [
            "_anim_list.csv", "_anim_names.csv", "_anim_groups.csv", "_anim_sets.csv", "_anim_descriptions.txt"
        ]
        var scoped: [String] = []
        var skipped: [String] = []

        for path in changedPaths {
            if isExcludedFromPush(path) {
                skipped.append(path)
                continue
            }
            if let selected {
                let allowedForEntry: Set<String> = catalogTables.union([
                    "riv/\(selected.src).riv",
                    "riv/\(selected.src)_preview.riv",
                    "pages/\(selected.pageStem).html",
                ])
                if allowedForEntry.contains(path) {
                    scoped.append(path)
                } else {
                    skipped.append(path)
                }
            } else {
                if isCatalogDeliverable(path, catalogTables: catalogTables) {
                    scoped.append(path)
                } else {
                    skipped.append(path)
                }
            }
        }

        return GitPushPlan(
            root: root,
            branch: branch,
            scopedFiles: scoped.sorted(),
            skippedUnrelated: skipped.sorted()
        )
    }

    static func executeGitPushPlan(_ plan: GitPushPlan, commitMessage: String) throws -> String {
        guard !plan.scopedFiles.isEmpty else {
            throw CatalogFailure(message: "No scoped catalog changes to stage or push.")
        }
        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            throw CatalogFailure(message: "A commit message is required.")
        }
        _ = try runGit(root: plan.root, arguments: ["add", "--"] + plan.scopedFiles)
        _ = try runGit(root: plan.root, arguments: ["commit", "-m", message])
        _ = try runGit(root: plan.root, arguments: ["push", "-u", "origin", plan.branch])
        return "Committed and pushed \(plan.scopedFiles.count) file(s) to origin/\(plan.branch)."
    }

    private static func isExcludedFromPush(_ path: String) -> Bool {
        let base = URL(fileURLWithPath: path).lastPathComponent
        if base == ".DS_Store" || path.hasPrefix(".catalog-") || path.contains("/__pycache__/") || path.hasPrefix("__pycache__/") {
            return true
        }
        if path.hasPrefix("CatalogInterface/build/") {
            return true
        }
        return false
    }

    private static func isCatalogDeliverable(_ path: String, catalogTables: Set<String>) -> Bool {
        if catalogTables.contains(path) { return true }
        if ["index.html", "head.html", "styles.css"].contains(path) { return true }
        if path.hasPrefix("pages/") || path.hasPrefix("riv/") || path.hasPrefix("fonts/") || path.hasPrefix("img/") {
            return true
        }
        if path.hasPrefix("set") && path.contains("/") {
            return true
        }
        return false
    }

    private static func runPython(_ configuration: CatalogConfiguration, arguments: [String]) async throws -> String {
        try await Task.detached {
            let process = Process()
            process.executableURL = configuration.python
            process.currentDirectoryURL = configuration.root
            process.arguments = ["-B"] + arguments
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            let outData = stdout.fileHandleForReading.readDataToEndOfFile()
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let outText = String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0 else {
                throw CatalogFailure(message: errText.isEmpty ? (outText.isEmpty ? "Python operation failed." : outText) : errText)
            }
            return outText
        }.value
    }

    private static func runGit(root: URL, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = root
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let outText = String(decoding: outData, as: UTF8.self)
        let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw CatalogFailure(message: errText.isEmpty ? "Git command failed." : errText)
        }
        return outText
    }
}
