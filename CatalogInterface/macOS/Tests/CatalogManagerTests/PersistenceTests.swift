import Foundation
import XCTest
@testable import CatalogManager

final class PersistenceTests: XCTestCase {
    func testBridgeSaveAndConflictPreserveCatalogBytes() async throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RiveCatalogTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("riv"), withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        for name in ["catalog_cli.py", "catalog_core.py", "catalog_persistence.py", "_navigation.py"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        try Data("fixture".utf8).write(to: root.appendingPathComponent("riv/crm1_demo_v1.riv"))
        let table = root.appendingPathComponent("_anim_list.csv")
        let original = Data("src,size,preview,params...\r\n-crm1_demo_v1,80XLAYOUT,,future:keep,\r\n".utf8)
        try original.write(to: table)
        try Data("id,name\r\ncrm1,Original\r\nunused,Preserved\r\n".utf8).write(to: root.appendingPathComponent("_anim_names.csv"))
        let configuration = CatalogConfiguration(root: root, python: URL(fileURLWithPath: "/usr/bin/python3"))
        let snapshot = try await CatalogBridge.load(configuration)
        let entry = try XCTUnwrap(snapshot.entries.first)
        XCTAssertEqual(entry.animationId, "crm1")
        XCTAssertEqual(entry.src, "crm1_demo_v1")
        XCTAssertEqual(entry.displayName, "Original")
        XCTAssertEqual(entry.sizeX, "80")
        XCTAssertEqual(entry.sizeY, "layout")
        let saved = try await CatalogBridge.save(configuration, revision: snapshot.revision,
                                                edits: [CatalogEdit(id: entry.id, name: "Новое, имя")])
        XCTAssertEqual(saved.entries.first?.name, "Новое, имя")
        XCTAssertEqual(try Data(contentsOf: table), original)
        try Data("{\"version\":1}\n".utf8).write(to: root.appendingPathComponent("_catalog.json"))
        do {
            _ = try await CatalogBridge.save(configuration, revision: saved.revision,
                                              edits: [CatalogEdit(id: entry.id, name: "Conflict")])
            XCTFail("An external metadata change must block saving.")
        } catch let error as CatalogFailure { XCTAssertEqual(error.code, "conflict") }
        let reloaded = try await CatalogBridge.load(configuration)
        XCTAssertEqual(reloaded.entries.first?.name, "Новое, имя")
    }

    func testBridgeGroupPersistenceSurvivesVersionChangeAndConflict() async throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RiveGroupsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("riv"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for name in ["catalog_cli.py", "catalog_core.py", "catalog_persistence.py", "_navigation.py"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        try Data("fixture".utf8).write(to: root.appendingPathComponent("riv/01_demo_v1.riv"))
        try Data("fixture".utf8).write(to: root.appendingPathComponent("riv/01_demo_v2.riv"))
        let table = root.appendingPathComponent("_anim_list.csv")
        try Data("src,size,preview\r\n01_demo_v1,80x80,\r\n".utf8).write(to: table)
        let configuration = CatalogConfiguration(root: root, python: URL(fileURLWithPath: "/usr/bin/python3"))
        let snapshot = try await CatalogBridge.load(configuration)
        let entry = try XCTUnwrap(snapshot.entries.first)
        XCTAssertEqual(entry.groups, [])
        let saved = try await CatalogBridge.save(
            configuration,
            revision: snapshot.revision,
            edits: [CatalogEdit(id: entry.id, groups: ["Welltory", "Personal"])]
        )
        XCTAssertEqual(saved.entries.first?.groups, ["Welltory", "Personal"])
        // External edit to _anim_groups.csv must trigger conflict detection.
        let groupsURL = root.appendingPathComponent("_anim_groups.csv")
        try (Data("filename,artboard_mode,artboard,trigger,group\r\n01_demo,implicit,main,,Crew Mingle\r\n".utf8))
            .write(to: groupsURL)
        do {
            _ = try await CatalogBridge.save(
                configuration,
                revision: saved.revision,
                edits: [CatalogEdit(id: entry.id, groups: ["Welltory"])]
            )
            XCTFail("An external _anim_groups.csv change must trigger a conflict.")
        } catch let error as CatalogFailure {
            XCTAssertEqual(error.code, "conflict")
        }
        // Version change preserves group membership across reload.
        try Data("src,size,preview\r\n01_demo_v2,80x80,\r\n".utf8).write(to: table)
        let reloaded = try await CatalogBridge.load(configuration)
        XCTAssertEqual(reloaded.entries.first?.src, "01_demo_v2")
        XCTAssertEqual(reloaded.entries.first?.groups, ["Crew Mingle"])
    }

    @MainActor
    func testOperationsGenerateSyncAndScopedGitPushPlans() async throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RiveOpsTests-\(UUID().uuidString)")
        let iosRoot = FileManager.default.temporaryDirectory.appendingPathComponent("RiveIosTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("riv"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("pages"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: iosRoot.appendingPathComponent("riv"), withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: iosRoot)
        }
        for name in ["_generate_html.py", "_custom_sets.py", "_navigation.py", "catalog_core.py",
                     "catalog_cli.py", "catalog_persistence.py", "head.html", "styles.css", "bg_button.riv"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        try Data("fixture".utf8).write(to: root.appendingPathComponent("riv/01_demo_v1.riv"))
        try Data("src,size,preview\n01_demo_v1,80x80,\n".utf8).write(to: root.appendingPathComponent("_anim_list.csv"))
        try Data("filename,name,variant\n01_demo,Demo,\n".utf8).write(to: root.appendingPathComponent("_anim_names.csv"))
        try Data().write(to: root.appendingPathComponent("_anim_sets.csv"))
        try Data().write(to: root.appendingPathComponent("_anim_descriptions.txt"))

        let configuration = CatalogConfiguration(root: root, python: URL(fileURLWithPath: "/usr/bin/python3"))
        let singleOutput = try await CatalogOperations.generatePage(configuration, pageStem: "01_demo_v1")
        XCTAssertTrue(singleOutput.contains("01_demo_v1.html"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("pages/01_demo_v1.html").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path))

        let allOutput = try await CatalogOperations.generateAll(configuration)
        XCTAssertTrue(allOutput.contains("index.html"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path))

        // Safe Sync does not delete extra destination files.
        let extraDestRiv = iosRoot.appendingPathComponent("riv/unrelated.riv")
        try Data("keep".utf8).write(to: extraDestRiv)
        let syncPlan = try CatalogOperations.buildSyncPlan(root: root, destinationRoot: iosRoot)
        XCTAssertEqual(syncPlan.filesToCopy.map(\.relativePath), ["_anim_list.csv", "riv/01_demo_v1.riv"])
        XCTAssertEqual(syncPlan.unreferencedInDestination, ["unrelated.riv"])
        let syncSummary = try CatalogOperations.executeSyncPlan(syncPlan)
        XCTAssertTrue(syncSummary.contains("Synced 2 file(s)"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: extraDestRiv.path))

        // Scoped Git Push plan excludes .DS_Store and unrelated files.
        let gitInit = Process()
        gitInit.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        gitInit.currentDirectoryURL = root
        gitInit.arguments = ["init", "-q"]
        try gitInit.run()
        gitInit.waitUntilExit()
        try Data("junk".utf8).write(to: root.appendingPathComponent(".DS_Store"))
        try Data("notes".utf8).write(to: root.appendingPathComponent("notes.txt"))
        let snapshot = try await CatalogBridge.load(configuration)
        let pushPlan = try CatalogOperations.buildGitPushPlan(root: root, selected: snapshot.entries.first)
        XCTAssertTrue(pushPlan.scopedFiles.contains("pages/01_demo_v1.html"))
        XCTAssertTrue(pushPlan.scopedFiles.contains("riv/01_demo_v1.riv"))
        XCTAssertFalse(pushPlan.scopedFiles.contains("index.html"))
        XCTAssertTrue(pushPlan.skippedUnrelated.contains(".DS_Store"))
        XCTAssertTrue(pushPlan.skippedUnrelated.contains("notes.txt"))
    }
}
