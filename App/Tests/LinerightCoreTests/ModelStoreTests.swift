import Foundation
@testable import LinerightCore
import XCTest

final class ModelStoreTests: XCTestCase {
    func testImportRejectsWrongDigestThenPublishesVerifiedCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("weights")
        let store = ModelStore(directory: root.appending(path: "installed/model"), assets: [
            .init("weights", 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        ])
        try Data("bad".utf8).write(to: file)
        do {
            try await store.install(from: root) { _ in }
            XCTFail("Published corrupt model")
        } catch CocoaError.fileReadCorruptFile {}
        XCTAssertFalse(store.installed)
        try Data("abc".utf8).write(to: file)
        try await store.install(from: root) { _ in }
        XCTAssertTrue(store.complete)
        try Data("bad".utf8).write(to: file)
        try await store.verifyInstalled()
    }

    func testPinnedModelImport() async throws {
        guard let path = ProcessInfo.processInfo.environment["GEMMA_IMPORT"] else {
            throw XCTSkip("Set GEMMA_IMPORT to the benchmark snapshot for offline verification")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ModelStore(directory: folder.appendingPathComponent("model"), assets: ModelStore.manifest)
        try await store.install(from: URL(fileURLWithPath: path)) { _ in }
        XCTAssertTrue(store.complete)
        try await store.verifyInstalled()
    }

    func testPinnedDownload() async throws {
        guard ProcessInfo.processInfo.environment["GEMMA_DOWNLOAD_TEST"] == "1" else {
            throw XCTSkip("Set GEMMA_DOWNLOAD_TEST=1 to exercise a small live download")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ModelStore(directory: folder.appendingPathComponent("model"),
                               assets: ModelStore.manifest.filter { $0.name == "tokenizer_config.json" })
        let progress = expectation(description: "Progress before completion")
        progress.assertForOverFulfill = false
        try await store.install(from: nil) { event in
            if case .transferring(let bytes) = event, bytes > 0 && bytes < store.total { progress.fulfill() }
        }
        await fulfillment(of: [progress], timeout: 2)
        XCTAssertTrue(store.complete)
    }

    func testCancelDownloadDoesNotPublishPartialModel() async throws {
        guard ProcessInfo.processInfo.environment["GEMMA_DOWNLOAD_TEST"] == "1" else {
            throw XCTSkip("Set GEMMA_DOWNLOAD_TEST=1 for live cancellation")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ModelStore(directory: folder.appendingPathComponent("model"),
                               assets: ModelStore.manifest.filter { $0.name == "tokenizer.json" })
        let progress = expectation(description: "Started")
        progress.assertForOverFulfill = false
        let task = Task {
            try await store.install(from: nil) { event in
                if case .transferring = event { progress.fulfill() }
            }
        }
        await fulfillment(of: [progress], timeout: 20)
        task.cancel()
        do {
            try await task.value
            XCTFail("Cancelled model was installed")
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
