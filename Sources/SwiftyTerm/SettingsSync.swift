import Foundation

// Each Mac writes its own file. Revisions let an offline Mac reconcile
// individual edits and removals without replacing another Mac's entire setup.
struct SettingsSyncChange: Codable, Equatable, Sendable {
    var data: Data?
    var editID: UUID?
}

struct SettingsSyncEntry: Codable, Sendable {
    let revision: Int
    let device: UUID
    let change: SettingsSyncChange
}

struct LocalSettingsSyncState: Codable {
    var folderBookmark: Data
    let device: UUID
    var observed: [String: Data]
    var needsSeed = true
    var pending: [String: SettingsSyncChange] = [:]
    var known: [String: SettingsSyncEntry] = [:]

    mutating func record(_ values: [String: Data]) {
        for key in Set(observed.keys).union(values.keys) where observed[key] != values[key] {
            pending[key] = SettingsSyncChange(data: values[key], editID: UUID())
        }
        observed = values
    }
}

private struct SettingsSyncFile: Codable {
    let schema: Int
    let device: UUID
    var entries: [String: SettingsSyncEntry]

    init(device: UUID, entries: [String: SettingsSyncEntry] = [:]) {
        self.schema = 1
        self.device = device
        self.entries = entries
    }
}

enum SettingsSyncError: LocalizedError {
    case downloading
    case unreadableFile(String)
    case revisionExhausted

    var errorDescription: String? {
        switch self {
        case .downloading: "Waiting for iCloud Drive to download the settings."
        case let .unreadableFile(name): "The sync file “\(name)” is unreadable or uses a newer format."
        case .revisionExhausted: "The sync revision counter is out of range."
        }
    }
}

actor SettingsSync {
    private let prefix = "SwiftyTerm-"
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    func reconcile(
        in folder: URL,
        device: UUID,
        seed: [String: Data]?,
        changes: [String: SettingsSyncChange],
        known: [String: SettingsSyncEntry]
    ) throws -> [String: SettingsSyncEntry] {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()

        let files = FileManager.default
        let urls = try files.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey]
        )
        let localName = prefix + device.uuidString + ".json"
        let localURL = folder.appendingPathComponent(localName)
        var remote: [SettingsSyncFile] = []
        for url in urls where url.lastPathComponent != localName {
            guard let otherDevice = deviceID(for: url.lastPathComponent) else { continue }
            remote.append(try read(at: url, device: otherDevice))
        }

        // A read-only refresh shouldn't replace the file or interfere with
        // iCloud Drive while it is propagating a change.
        if seed == nil && changes.isEmpty {
            if urls.contains(where: { $0.lastPathComponent == localName }) {
                remote.append(try read(at: localURL, device: device))
            }
            return merged(remote, starting: known)
        }

        var coordinationError: NSError?
        var result: Result<[String: SettingsSyncEntry], Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: localURL, options: .forReplacing, error: &coordinationError) { url in
            result = Result {
                let local = urls.contains(where: { $0.lastPathComponent == localName }) || files.fileExists(atPath: url.path)
                    ? try readUncoordinated(at: url, device: device)
                    : SettingsSyncFile(device: device)
                return try writeChanges(local, remote: remote, seed: seed, changes: changes, known: known, at: url)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw SettingsSyncError.unreadableFile(localName) }
        return try result.get()
    }

    private func deviceID(for filename: String) -> UUID? {
        guard filename.hasPrefix(prefix), filename.hasSuffix(".json") else { return nil }
        return UUID(uuidString: String(filename.dropFirst(prefix.count).dropLast(".json".count)))
    }

    private func read(at url: URL, device: UUID) throws -> SettingsSyncFile {
        var coordinationError: NSError?
        var result: Result<SettingsSyncFile, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
            result = Result { try readUncoordinated(at: coordinated, device: device) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw SettingsSyncError.unreadableFile(url.lastPathComponent) }
        return try result.get()
    }

    private func readUncoordinated(at url: URL, device: UUID) throws -> SettingsSyncFile {
        let diagnostic = SettingsSyncError.unreadableFile(url.lastPathComponent)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey])
        if values.ubiquitousItemDownloadingStatus == .notDownloaded {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw SettingsSyncError.downloading
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let file = try? JSONDecoder().decode(SettingsSyncFile.self, from: Data(contentsOf: url)),
              file.schema == 1, file.device == device, file.entries.values.allSatisfy({ $0.revision > 0 && $0.device == device }) else {
            throw diagnostic
        }
        return file
    }

    private func writeChanges(
        _ existing: SettingsSyncFile, remote: [SettingsSyncFile], seed: [String: Data]?,
        changes: [String: SettingsSyncChange], known: [String: SettingsSyncEntry], at url: URL
    ) throws -> [String: SettingsSyncEntry] {
        var local = existing
        let current = merged(remote + [local], starting: known)
        var updates = (seed ?? [:]).filter { current[$0.key] == nil }.mapValues { SettingsSyncChange(data: $0) }
        for (key, pending) in changes {
            // Legacy queued edits lack an ID. Treat a matching value as a
            // retry only if its device-file revision is newer than the cache.
            if let written = existing.entries[key], written.change == pending,
               pending.editID != nil || written.revision > (known[key]?.revision ?? 0) {
                // This edit reached the device file before its local acknowledgement.
                continue
            }
            updates[key] = pending
        }
        if !updates.isEmpty {
            let revision = current.values.map(\.revision).max() ?? 0
            guard revision < Int.max else { throw SettingsSyncError.revisionExhausted }
            for (key, change) in updates {
                local.entries[key] = SettingsSyncEntry(revision: revision + 1, device: local.device, change: change)
            }
            try Task.checkCancellation()
            try encoder.encode(local).write(to: url, options: .atomic)
        }
        return merged([local], starting: current)
    }

    private func merged(
        _ files: [SettingsSyncFile], starting known: [String: SettingsSyncEntry]
    ) -> [String: SettingsSyncEntry] {
        var result = known
        for file in files {
            for (key, entry) in file.entries {
                if let current = result[key],
                   (current.revision, current.device.uuidString) >= (entry.revision, entry.device.uuidString) {
                    continue
                }
                result[key] = entry
            }
        }
        return result
    }
}
