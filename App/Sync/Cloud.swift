import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct DataFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw TransferError.invalid }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

actor FolderIO {
    private func scoped<T>(_ url: URL, _ action: () throws -> T) rethrows -> T {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try action()
    }

    private func coordinate<T>(_ url: URL, writing: Bool = false, _ action: (URL) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator()
        if writing {
            coordinator.coordinate(writingItemAt: url, options: [], error: &error) { path in
                result = Result { try action(path) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error) { path in
                result = Result { try action(path) }
            }
        }
        guard error == nil, let result else { throw TransferError.unavailable }
        return try result.get()
    }

    private func bytes(_ file: URL, limit: Int) throws -> Data {
        guard limit > 0 else { throw TransferError.size }
        return try coordinate(file) { url in
            let meta = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard meta.isSymbolicLink != true, meta.isRegularFile == true else { throw TransferError.invalid }
            guard (meta.fileSize ?? 0) <= limit else { throw TransferError.size }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var data = Data()
            while let chunk = try handle.read(upToCount: min(262144, limit + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
                guard data.count <= limit else { throw TransferError.size }
            }
            return data
        }
    }

    func readFile(_ file: URL) throws -> [JournalRecord] {
        try scoped(file) { try Exchange.manualFile(bytes(file, limit: Exchange.byteLimit)) }
    }

    func readText(_ text: String) throws -> [JournalRecord] {
        try Exchange.pasted(text)
    }

    func history(_ file: URL) throws -> [HistoryCandidate] {
        try scoped(file) { try HistoryCandidate.scan(bytes(file, limit: 32 * 1024 * 1024)) }
    }

    func bookmark(_ url: URL) throws -> Data {
        try scoped(url) {
            try checkStarter(url)
            return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }

    private func checkStarter(_ folder: URL) throws {
        let starter = folder.appendingPathComponent("Anxin-start.json")
        guard let items = try? Exchange.read(bytes(starter, limit: 1024)), items.isEmpty else {
            throw TransferError.folder
        }
    }

    private func resolve(_ data: Data) throws -> URL {
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw TransferError.unavailable }
        return url
    }

    func download(_ data: Data) throws -> [JournalRecord] {
        let folder = try resolve(data)
        return try scoped(folder) {
            try checkStarter(folder)
            let files = try coordinate(folder) { url in
                try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                    options: .skipsHiddenFiles).filter {
                    $0.lastPathComponent.hasPrefix("Anxin-") && $0.pathExtension == "json" && $0.lastPathComponent != "Anxin-start.json"
                }
            }
            guard files.count <= 2000 else { throw TransferError.size }
            var remaining = 64 * 1024 * 1024
            var records = [JournalRecord]()
            for file in files {
                try Task.checkCancellation()
                let payload = try bytes(file, limit: min(remaining, Exchange.byteLimit))
                remaining -= payload.count
                records += try Exchange.read(payload)
                guard records.count <= 50000 else { throw TransferError.size }
            }
            return Array(try Exchange.latest(records).values)
        }
    }

    func upload(_ rows: [JournalRecord], bookmark: Data) throws {
        guard !rows.isEmpty else { return }
        let data = try Exchange(records: rows).encode()
        let folder = try resolve(bookmark)
        try scoped(folder) {
            try checkStarter(folder)
            let target = folder.appendingPathComponent("Anxin-\(UUID().uuidString).json")
            try Task.checkCancellation()
            try coordinate(target, writing: true) { try data.write(to: $0, options: .atomic) }
        }
    }
}

@MainActor
final class FolderSync: ObservableObject {
    static let key = "privateFolder"
    @Published private(set) var connected = UserDefaults.standard.data(forKey: key) != nil
    @Published private(set) var busy = false
    @Published var status = ""
    @Published var pending: [JournalRecord] = []
    let io = FolderIO()

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        connected = false
        pending = []
        status = "已断开。原文件仍保留在所选位置。"
    }

    func run(_ context: ModelContext, connect url: URL? = nil) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let url {
                let value = try await io.bookmark(url)
                try Task.checkCancellation()
                UserDefaults.standard.set(value, forKey: Self.key)
                connected = true
            }
            guard let bookmark = UserDefaults.standard.data(forKey: Self.key) else { return }
            let remote = try await io.download(bookmark)
            try Task.checkCancellation()
            guard connected else { return }
            let local = try Journal.snapshot(context)
            let send = try Exchange.changes(from: local, to: remote)
            pending = try Exchange.changes(from: remote, to: local)
            try await io.upload(send, bookmark: bookmark)
            status = "\(Date.now.formatted(date: .abbreviated, time: .shortened)) · 已写入 \(send.count) 条变更，待核对 \(pending.count) 条。"
        } catch is CancellationError {
            status = "已暂停，返回前台后重试。"
        } catch { status = (error as? TransferError ?? .unavailable).localizedDescription }
    }
}
