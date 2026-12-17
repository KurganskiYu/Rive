import Foundation

struct CatalogEntry: Decodable, Identifiable, Sendable {
    let id: String
    let src: String
    let animationId: String?
    let hidden: Bool
    let label: String
    let name: String
    let size: String
    let sizeX: String
    let sizeY: String
    let preview: String
    let hasPreview: Bool
    let artboard: String
    let artboardMode: String
    let stateMachine: String
    let trigger: String?
    let version: Int?
    let number: Int?
    let fileSize: Int?
    let pageStem: String
    let gpu: Bool
    let parameters: [CatalogParameter]
    let notes: [String]
    let groups: [String]

    var displayName: String {
        if let animationId, label.hasPrefix(animationId + " ") {
            return String(label.dropFirst(animationId.count + 1))
        }
        guard number != nil, let separator = label.firstIndex(of: " ") else { return label }
        return String(label[label.index(after: separator)...])
    }

    var tags: [String] {
        var result: [String] = []
        if hasPreview { result.append("P") }
        if parameters.contains(where: { $0.kind == "font" }) { result.append("F") }
        if parameters.contains(where: { ["num", "v_num"].contains($0.kind) }) { result.append("N") }
        if parameters.contains(where: { ["bol", "v_bol"].contains($0.kind) }) { result.append("B") }
        if parameters.contains(where: { $0.kind == "txt" }) { result.append("S") }
        if parameters.contains(where: { $0.kind == "enum" }) { result.append("E") }
        if trigger?.isEmpty == false { result.append("T") }
        if !notes.isEmpty { result.append("n") }
        return result
    }
}

struct CatalogParameter: Decodable, Sendable {
    let token: String
    let kind: String
    let name: String
    let defaultValue: String?

    enum CodingKeys: String, CodingKey {
        case token, kind, name
        case defaultValue = "default"
    }

    var strippedName: String {
        Self.stripQuotes(name)
    }

    var booleanValue: Bool {
        let normalized = (defaultValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return ["true", "1", "yes", "y", "on", "checked"].contains(normalized)
    }

    var numberSpec: (value: Float, min: Float, max: Float) {
        if let defaultValue {
            let pattern = #"^\s*(-?(?:\d+(?:\.\d*)?|\.\d+))\s*:\s*(-?(?:\d+(?:\.\d*)?|\.\d+))\s*-\s*(-?(?:\d+(?:\.\d*)?|\.\d+))\s*$"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: defaultValue, range: NSRange(defaultValue.startIndex..., in: defaultValue)),
               match.numberOfRanges == 4,
               let currentRange = Range(match.range(at: 1), in: defaultValue),
               let minRange = Range(match.range(at: 2), in: defaultValue),
               let maxRange = Range(match.range(at: 3), in: defaultValue),
               let current = Float(defaultValue[currentRange]),
               let minValue = Float(defaultValue[minRange]),
               let maxValue = Float(defaultValue[maxRange]) {
                return (current, minValue, maxValue)
            }
            if let value = Float(defaultValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return (value, Swift.min(0, value), Swift.max(100, value))
            }
        }
        return (0, 0, 100)
    }

    var enumSpec: (defaultChoice: String, options: [String]) {
        let raw = defaultValue ?? ""
        let defaultPart: String
        let optionsPart: String
        if let colon = raw.firstIndex(of: ":") {
            defaultPart = String(raw[..<colon])
            optionsPart = String(raw[raw.index(after: colon)...])
        } else {
            defaultPart = ""
            optionsPart = raw
        }
        var options = optionsPart.split(separator: "|")
            .map { Self.stripQuotes(String($0)) }
            .filter { !$0.isEmpty }
        var choice = Self.stripQuotes(defaultPart)
        if !choice.isEmpty && !options.contains(choice) {
            options.insert(choice, at: 0)
        }
        if choice.isEmpty, let first = options.first {
            choice = first
        }
        return (choice, options)
    }

    var fontSpec: (label: String, file: String) {
        if let defaultValue, !defaultValue.isEmpty {
            return (strippedName, Self.stripQuotes(defaultValue))
        }
        return ("Font", strippedName)
    }

    private static func stripQuotes(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2 && trimmed.first == "\"" && trimmed.last == "\"" {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }
}

struct CatalogDiagnostic: Decodable, Sendable {
    let severity: String
    let line: Int
    let field: String
    let message: String
}

struct CatalogSnapshot: Decodable, Sendable {
    let entries: [CatalogEntry]
    let diagnostics: [CatalogDiagnostic]
    let revision: String
}

struct CatalogEdit: Encodable, Sendable {
    let id: String
    let fields: [String]?
    let name: String?
    let groups: [String]?

    init(id: String, fields: [String]? = nil, name: String? = nil, groups: [String]? = nil) {
        self.id = id
        self.fields = fields
        self.name = name
        self.groups = groups
    }
}

struct CatalogFailure: LocalizedError {
    let message: String
    var code: String? = nil
    var diagnostics: [CatalogDiagnostic] = []
    var errorDescription: String? { message }
}

struct CatalogConfiguration: Sendable {
    let root: URL
    let python: URL

    static func current() throws -> Self {
        var root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        var python = URL(fileURLWithPath: "/usr/bin/python3")
        var arguments = Array(CommandLine.arguments.dropFirst())
        while !arguments.isEmpty {
            let argument = arguments.removeFirst()
            guard ["--root", "--python"].contains(argument), !arguments.isEmpty else {
                throw CatalogFailure(message: "Usage: CatalogManager [--root path] [--python executable]")
            }
            let value = URL(fileURLWithPath: arguments.removeFirst()).standardizedFileURL
            if argument == "--root" { root = value } else { python = value }
        }
        return Self(root: root, python: python)
    }
}

enum CatalogBridge {
    private struct Response: Decodable {
        let version: Int
        let success: Bool
        let data: CatalogSnapshot?
        let error: String?
        let errorCode: String?
    }

    private struct Request: Encodable {
        let version = 1
        let command: String
        let root: String
        let baseRevision: String?
        let edits: [CatalogEdit]?
    }

    static func load(_ configuration: CatalogConfiguration) async throws -> CatalogSnapshot {
        try await execute(configuration, command: "load")
    }

    static func save(_ configuration: CatalogConfiguration, revision: String,
                     edits: [CatalogEdit]) async throws -> CatalogSnapshot {
        try await execute(configuration, command: "save", revision: revision, edits: edits)
    }

    static func recover(_ configuration: CatalogConfiguration) async throws -> CatalogSnapshot {
        try await execute(configuration, command: "recover")
    }

    private static func execute(_ configuration: CatalogConfiguration, command: String,
                                revision: String? = nil, edits: [CatalogEdit]? = nil) async throws -> CatalogSnapshot {
        let task = Task.detached {
            let process = Process()
            process.executableURL = configuration.python
            process.currentDirectoryURL = configuration.root
            process.arguments = ["-B", configuration.root.appendingPathComponent("catalog_cli.py").path]
            let input = Pipe()
            let output = Pipe()
            let errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            let request = try encoder.encode(Request(
                command: command, root: configuration.root.path, baseRevision: revision, edits: edits
            ))
            var inputClosed = false
            defer {
                if !inputClosed { input.fileHandleForWriting.closeFile() }
                if process.isRunning { process.terminate() }
            }
            let (stdout, stderr) = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try process.run()
                if Task.isCancelled { process.terminate() }
                async let outputData = Task.detached {
                    output.fileHandleForReading.readDataToEndOfFile()
                }.value
                async let errorData = Task.detached {
                    errors.fileHandleForReading.readDataToEndOfFile()
                }.value
                if !Task.isCancelled {
                    try input.fileHandleForWriting.write(contentsOf: request)
                }
                input.fileHandleForWriting.closeFile()
                inputClosed = true
                process.waitUntilExit()
                let data = await outputData
                let errors = String(decoding: await errorData, as: UTF8.self)
                try Task.checkCancellation()
                return (data, errors)
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let response: Response
            do {
                response = try decoder.decode(Response.self, from: stdout)
            } catch {
                throw CatalogFailure(message: "Invalid catalog response (exit \(process.terminationStatus)): \(stderr)\n\(error.localizedDescription)")
            }
            guard response.version == 1 else {
                throw CatalogFailure(message: "Unsupported catalog protocol version.")
            }
            guard process.terminationStatus == 0, response.success, let snapshot = response.data else {
                throw CatalogFailure(
                    message: response.error ?? "Catalog command failed: \(stderr)",
                    code: response.errorCode, diagnostics: response.data?.diagnostics ?? []
                )
            }
            guard stderr.isEmpty else {
                throw CatalogFailure(message: "Catalog command reported an error: \(stderr)")
            }
            return snapshot
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
