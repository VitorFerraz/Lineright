import Foundation

public struct ModelStore: Sendable {
    public static let revision = "4f665a4c50ecfe4ecdc34056ab52fe3e3c4abf9e"
    static let manifest = [
        Asset("config.json", 928, "1ec76c3aa6640ad351da97962d9d02672490ad5363aad5b791517d0e605e0058"),
        Asset("tokenizer_config.json", 1156999, "bfe25c2735e395407beb78456ea9a6984a1f00d8c16fa04a8b75f2a614cf53e1"),
        Asset("tokenizer.json", 33384568, "4667f2089529e8e7657cfb6d1c19910ae71ff5f28aa7ab2ff2763330affad795"),
        Asset("tokenizer.model", 4689074, "1299c11d7cf632ef3b4e11937501358ada021bbdf7c47638d13c0ee982f2e79c"),
        Asset("added_tokens.json", 35, "50b2f405ba56a26d4913fd772089992252d7f942123cc0a034d96424221ba946"),
        Asset("special_tokens_map.json", 662, "2f7b0adf4fb469770bb1490e3e35df87b1dc578246c5e7e6fc76ecf33213a397"),
        Asset("model.safetensors.index.json", 79914, "d4d8fb0c387778633df070716187884efce2ace932802e88005d11ad5d3f554a"),
        Asset("model.safetensors", 2560876251, "4992b5af91dcece8eb3911dd02c4196a7bb88c5379918f19a0b1e1be93f64ac6"),
    ]
    let assets: [Asset]
    public let directory: URL
    public var total: Int64 { assets.reduce(0) { $0 + $1.bytes } }
    public var installed: Bool { FileManager.default.fileExists(atPath: directory.path) }
    public var complete: Bool {
        assets.allSatisfy { $0.matchesSize(directory.appendingPathComponent($0.name)) }
    }

    public init() {
        self.init(directory: URL.applicationSupportDirectory
            .appending(path: "Lineright/Models/gemma-3-4b-\(Self.revision)"), assets: Self.manifest)
    }

    init(directory: URL, assets: [Asset]) {
        self.directory = directory
        self.assets = assets
    }

    public enum Event: Sendable {
        case transferring(Int64)
        case verifying
    }

    private func verify(_ folder: URL) throws {
        for asset in assets { try asset.verify(folder.appendingPathComponent(asset.name)) }
    }

    public func verifyInstalled() async throws { try verify(directory) }

    /// Publish only a complete, verified snapshot. Never move or modify the import source.
    public func install(from source: URL?, progress: @escaping @Sendable (Event) -> Void) async throws {
        let fm = FileManager.default
        let parent = directory.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        var done: Int64 = 0
        for asset in assets {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(asset.name)
            if let source {
                let file = source.appendingPathComponent(asset.name)
                guard asset.matchesSize(file) else { throw CocoaError(.fileReadCorruptFile) }
                try fm.copyItem(at: file, to: target)
            } else {
                let url = URL(string: "https://huggingface.co/mlx-community/gemma-3-text-4b-it-4bit/resolve/\(Self.revision)/\(asset.name)")!
                let transfer = FileTransfer(target: target) { [done] bytes in progress(.transferring(done + bytes)) }
                try await transfer.download(url)
            }
            done += asset.bytes
            progress(.transferring(done))
        }
        progress(.verifying)
        try verify(staging)
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: directory)
    }
}
