import Foundation
import LibronixCore

/// LX3 installation: only the resources chosen in the catalog (plus what they require)
/// are downloaded, decrypted, verified file by file and committed to the library.
extension ResourcePackageInstaller {
    func fetchCatalog(_ code: ResourceCatalogCode) async throws -> ResourceCatalog {
        let file = try await transport.fetch(code.url, maximumBytes: 64 * 1_024 * 1_024) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        return try code.openCatalog(Data(contentsOf: file))
    }

    func installedIDs() -> Set<String> {
        Set(((try? existingResources()) ?? []).map(\.id))
    }

    func install(_ catalog: ResourceCatalog, selected: Set<String>,
                 event: @escaping @Sendable (ResourceDownloadEvent) async -> Void) async throws -> ResourceDownloadResult {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              (try? cache.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { throw LibronError.invalid("Invalid download destination") }
        let plan = catalog.plan(for: selected)
        await event(.collection(catalog.title, plan.map { ResourceDownloadItem(id: $0.id, title: $0.title) }))
        var result = ResourceDownloadResult()
        var library = try existingResources()
        for entry in plan {
            try Task.checkCancellation()
            if entry.hidden { result.hiddenIDs.insert(entry.id) }
            do {
                let existing = library.first { $0.id == entry.id }?.packageLocation
                await event(.progress(entry.id, 0, "Comprobando archivos instalados…"))
                if let existing, try entry.matches(existing) {
                    result.installed.append(entry.title); await event(.finished(entry.id, .installed, nil)); continue
                }
                let target = try ResourceDownloadPaths.member(entry.packageName, under: root)
                if fm.fileExists(atPath: target.path), try LibronPackage.read(target).1.id != entry.id {
                    throw LibronError.invalid("Otro recurso utiliza el mismo nombre de archivo.")
                }
                let parts = try await download(entry.archive) { fraction, text in
                    Task { await event(.progress(entry.id, fraction * 0.9, text)) }
                }
                await event(.progress(entry.id, 0.92, "Descifrando y verificando…"))
                let stage = root.appendingPathComponent(".download-" + UUID().uuidString, isDirectory: true)
                try fm.createDirectory(at: stage, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: stage) }
                try unpack(entry.archive, files: entry.files, parts: parts, into: stage)
                guard try LibronPackage.read(stage, verify: true).1.id == entry.id else { throw LibronError.invalid("La identidad del recurso no coincide.") }
                try Task.checkCancellation()
                await event(.progress(entry.id, 0.97, "Instalando…"))
                let updated = try commit(stage: stage, id: entry.id, target: target, existing: existing, library: &library)
                for part in parts { try? fm.removeItem(at: part) }
                if updated { result.updated.append(entry.title); await event(.finished(entry.id, .updated, nil)) }
                else { result.new.append(entry.title); await event(.finished(entry.id, .new, nil)) }
            } catch is CancellationError { throw CancellationError() }
            catch {
                if Task.isCancelled { throw CancellationError() }
                result.failed.append(entry.title)
                await event(.finished(entry.id, .failed, error.localizedDescription))
            }
        }
        if !plan.isEmpty {
            for support in catalog.support ?? [] { try await installSupport(support) }
        }
        return result
    }

    /// Moves a verified stage into the library; the previous edition is kept under backup/downloads.
    func commit(stage: URL, id: String, target: URL, existing: URL?, library: inout [LibraryResource]) throws -> Bool {
        let fm = FileManager.default
        let backup = root.appendingPathComponent(".download-backup-" + UUID().uuidString, isDirectory: true)
        let old = existing ?? (fm.fileExists(atPath: target.path) ? target : nil)
        if let old { try fm.moveItem(at: old, to: backup) }
        do {
            try fm.moveItem(at: stage, to: target)
            let resource = try LibronPackage.read(target, verify: true).1
            let fresh = try existingResources(excluding: id) + [resource]
            try LibronCatalog(resources: fresh).save(to: root)
            library = fresh
        } catch {
            try? fm.removeItem(at: target)
            if let old { try? fm.moveItem(at: backup, to: old) }
            throw error
        }
        guard old != nil else { return false }
        let history = root.appendingPathComponent("backup/downloads", isDirectory: true)
        try? fm.createDirectory(at: history, withIntermediateDirectories: true)
        try? fm.moveItem(at: backup, to: history.appendingPathComponent(UUID().uuidString + ".libron"))
        return true
    }

    /// Downloads every part (reusing verified cached parts) and returns them in order.
    private func download(_ archive: ResourceCatalogArchive, progress: @escaping @Sendable (Double, String) -> Void) async throws -> [URL] {
        let fm = FileManager.default
        var urls: [URL] = [], completed: Int64 = 0
        let total = Double(archive.encryptedBytes)
        for (index, part) in archive.parts.enumerated() {
            try Task.checkCancellation()
            let label = "Descargando…"
            let target = try ResourceDownloadPaths.member(part.sha256 + ".lxpart", under: cache)
            if fm.fileExists(atPath: target.path) {
                if try valid(target, part) { completed += part.bytes; urls.append(target); progress(Double(completed) / total, label); continue }
                try fm.removeItem(at: target)
            }
            let previous = completed
            for attempt in 0..<4 {
                do {
                    let downloaded = try await transport.fetch(part.url, maximumBytes: part.bytes) { fraction in
                        progress((Double(previous) + fraction * Double(part.bytes)) / total, label)
                    }
                    defer { try? fm.removeItem(at: downloaded) }
                    guard try valid(downloaded, part) else { throw LibronError.invalid("La descarga está incompleta o dañada.") }
                    try Task.checkCancellation()
                    try fm.moveItem(at: downloaded, to: target)
                    break
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    guard attempt < 3 else { throw error }
                    try await Task.sleep(for: .seconds(2 * (attempt + 1)))
                }
            }
            completed += part.bytes; urls.append(target)
        }
        return urls
    }
    private func valid(_ url: URL, _ part: ResourceCatalogPart) throws -> Bool {
        try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(part.bytes) && LibronPackage.hash(url) == part.sha256
    }

    /// Streams authenticated chunks, inflates each file and checks its SHA-256 before writing it.
    private func unpack(_ archive: ResourceCatalogArchive, files: [ResourceCatalogFile], parts: [URL], into stage: URL) throws {
        let fm = FileManager.default
        var reader = try ResourceArchiveDecryptor(archive: archive, parts: parts)
        defer { reader.close() }
        var buffer = Data(), offset = 0
        for file in files {
            try Task.checkCancellation()
            let needed = Int(file.packedBytes)
            while buffer.count - offset < needed {
                guard let chunk = try reader.next() else { throw LibronError.invalid("Encrypted resource is incomplete") }
                if offset > 0 { buffer = Data(buffer.dropFirst(offset)); offset = 0 }
                buffer.append(chunk)
            }
            let start = buffer.startIndex + offset
            let packed = Data(buffer[start..<(start + needed)]); offset += needed
            let plain = try ResourceDistributionCompression.inflate(packed, expectedBytes: Int(file.bytes))
            guard ResourcePackageInstaller.hash(plain) == file.sha256 else { throw LibronError.invalid("El recurso descargado no coincide con su firma.") }
            let output = try ResourceDownloadPaths.member(file.path, under: stage)
            try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try plain.write(to: output, options: .atomic)
        }
        guard buffer.count == offset, try reader.next() == nil else { throw LibronError.invalid("Encrypted resource has unexpected data") }
    }

    private func installSupport(_ support: ResourceCatalogSupport) async throws {
        let fm = FileManager.default
        let directory = try ResourceDownloadPaths.member(support.directory, under: root)
        let missing = support.files.filter { (try? LibronPackage.hash(directory.appendingPathComponent($0.path))) != $0.sha256 }
        guard !missing.isEmpty else { return }
        let parts = try await download(support.archive) { _, _ in }
        let stage = root.appendingPathComponent(".download-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        try unpack(support.archive, files: support.files, parts: parts, into: stage)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in missing {
            let target = try ResourceDownloadPaths.member(support.directory + "/" + file.path, under: root)
            // Never replace a different font the user already installed under the same name.
            guard !fm.fileExists(atPath: target.path) else { continue }
            try fm.moveItem(at: stage.appendingPathComponent(file.path), to: target)
        }
        for part in parts { try? fm.removeItem(at: part) }
    }
}
