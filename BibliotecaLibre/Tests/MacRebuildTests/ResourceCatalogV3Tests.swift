import Foundation
import CryptoKit
import Testing
import LibronixCore
@testable import MacRebuild

private actor CatalogFixtureTransport: ResourceDownloadTransport {
    let responses: [URL: Data]
    var requests: [URL] = []
    init(_ responses: [URL: Data]) { self.responses = responses }
    func fetch(_ url: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        requests.append(url)
        guard let data = responses[url], data.count <= maximumBytes else { throw LibronError.invalid("Missing authored response") }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: target); progress(1); return target
    }
    func urls() -> [URL] { requests }
}

@MainActor struct ResourceCatalogV3Tests {
    /// Authored zlib stream with stored DEFLATE blocks, independent of the inflater.
    private func storedZlib(_ plain: Data) -> Data {
        var out = Data([0x78, 0x01]); let bytes = Array(plain)
        var cursor = 0
        repeat {
            let count = min(65_535, bytes.count - cursor), final = cursor + count == bytes.count
            let n = UInt16(count), inverse = ~n
            out.append(final ? 1 : 0)
            out.append(contentsOf: [UInt8(n & 255), UInt8(n >> 8), UInt8(inverse & 255), UInt8(inverse >> 8)])
            out.append(contentsOf: bytes[cursor..<(cursor + count)]); cursor += count
        } while cursor < bytes.count
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in bytes { a = (a + UInt32(byte)) % 65_521; b = (b + a) % 65_521 }
        let adler = b << 16 | a
        out.append(contentsOf: [UInt8(adler >> 24), UInt8((adler >> 16) & 255), UInt8((adler >> 8) & 255), UInt8(adler & 255)])
        return out
    }
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    private func randomBytes(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: 0...255) }) }

    /// Packs one package the way the publishing tool does, split into parts of `partBytes`.
    private func entry(_ package: URL, language: String, type: String, partBytes: Int, responses: inout [URL: Data]) throws -> ResourceCatalogEntry {
        let resource = try LibronPackage.read(package, verify: true).1
        let enumerator = try #require(FileManager.default.enumerator(at: package, includingPropertiesForKeys: [.isRegularFileKey]))
        let urls = enumerator.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        let base = package.resolvingSymlinksInPath().pathComponents.count
        var files: [ResourceCatalogFile] = [], packed = Data()
        for url in urls.sorted(by: { $0.path < $1.path }) {
            // Pad with incompressible data so files cross 64 KiB chunks and part boundaries.
            let data = try Data(contentsOf: url), z = storedZlib(data)
            files.append(.init(path: url.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/"),
                               sha256: ResourcePackageInstaller.hash(data), bytes: Int64(data.count), packedBytes: Int64(z.count)))
            packed.append(z)
        }
        let key = randomBytes(32), nonce = randomBytes(8), chunk = 65_536
        let sealed = try ResourceArchiveDecryptor.seal(packed, key: SymmetricKey(data: key), noncePrefix: nonce, chunkBytes: chunk)
        var parts: [ResourceCatalogPart] = [], offset = 0
        while offset < sealed.count {
            let piece = sealed[offset..<min(sealed.count, offset + partBytes)]
            let url = URL(string: "https://files.example.com/\(UUID().uuidString).lxp")!
            responses[url] = Data(piece)
            parts.append(.init(url: url, bytes: Int64(piece.count), sha256: ResourcePackageInstaller.hash(Data(piece))))
            offset += partBytes
        }
        let archive = ResourceCatalogArchive(key: hex(key), nonce: hex(nonce), chunkBytes: chunk, packedBytes: Int64(packed.count),
                                             encryptedBytes: Int64(sealed.count), sha256: ResourcePackageInstaller.hash(sealed), parts: parts)
        return ResourceCatalogEntry(id: resource.id, title: resource.title, packageName: package.lastPathComponent, type: type,
                                    language: language, languages: [language], hidden: false, files: files, archive: archive)
    }

    @Test func codeRoundTripsAndRejectsDamage() throws {
        let key = SymmetricKey(size: .bits256), url = URL(string: "https://files.catbox.moe/abc123.lxc")!
        let code = try ResourceCatalogCode.encode(key: key, url: url)
        #expect(code.hasPrefix("LX3.") && code.count < 120)
        let decoded = try ResourceCatalogCode.decode("  " + code + "\n")
        #expect(decoded.url == url)
        #expect(decoded.key.withUnsafeBytes { Data($0) } == key.withUnsafeBytes { Data($0) })
        var damaged = Array(code); damaged[10] = damaged[10] == "A" ? "B" : "A"
        #expect(throws: (any Error).self) { try ResourceCatalogCode.decode(String(damaged)) }
        #expect(throws: (any Error).self) { try ResourceCatalogCode.decode(String(code.dropLast(3))) }
        let insecure = try ResourceCatalogCode.encode(key: key, url: url).replacingOccurrences(of: "LX3.", with: "LX2.")
        #expect(throws: (any Error).self) { try ResourceCatalogCode.decode(insecure) }
    }

    @Test func installsOnlySelectedLanguageFromMultiPartEncryptedCatalog() async throws {
        // Several sections below the fixture's 16-bit limits, together larger than one 64 KiB chunk.
        let filler = String(repeating: "Texto de estudio verificable. ", count: 1_500)
        let fixture = try AuthoredReaderFixture(documents: [[filler, filler + "2", filler + "3", filler + "4"], ["Texto em português."]]); defer { fixture.remove() }
        let source = fixture.root.appendingPathComponent("Source")
        let spanish = try LibronPackage.create(fixture.resources[0], in: source, backup: false)
        let portuguese = try LibronPackage.create(fixture.resources[1], in: source, backup: false)
        var responses: [URL: Data] = [:]
        let es = try entry(spanish, language: "es", type: "bible", partBytes: 50_000, responses: &responses)
        let pt = try entry(portuguese, language: "pt", type: "commentary", partBytes: 1_000_000, responses: &responses)
        #expect(es.archive.parts.count > 2)
        let catalog = ResourceCatalog(format: "org.libron.download.catalog", schemaVersion: 3, id: "fixture", title: "Fixture", resources: [es, pt])
        try catalog.validate()
        let key = SymmetricKey(size: .bits256), catalogURL = URL(string: "https://files.example.com/catalog.lxc")!
        responses[catalogURL] = try ResourceCatalogCode.sealCatalog(JSONEncoder().encode(catalog), key: key)
        let code = try ResourceCatalogCode.decode(ResourceCatalogCode.encode(key: key, url: catalogURL))
        let wrong = try ResourceCatalogCode.decode(ResourceCatalogCode.encode(key: SymmetricKey(size: .bits256), url: catalogURL))

        let root = fixture.root.appendingPathComponent("Library"), cache = fixture.root.appendingPathComponent("Cache")
        let transport = CatalogFixtureTransport(responses)
        let installer = ResourcePackageInstaller(root: root, cache: cache, transport: transport)
        await #expect(throws: (any Error).self) { try await installer.fetchCatalog(wrong) }
        let opened = try await installer.fetchCatalog(code)
        #expect(opened.resources.map(\.id) == [es.id, pt.id])

        let result = try await installer.install(opened, selected: [es.id]) { _ in }
        #expect(result.new == [es.title] && result.failed.isEmpty)
        let installed = try LibronCatalog.load(from: root).resources
        #expect(installed.map(\.id) == [es.id])
        #expect(try LibronPackage.read(try #require(installed.first?.packageLocation), verify: true).1.id == es.id)
        // Portuguese parts were never requested.
        let requested = Set(await transport.urls())
        #expect(pt.archive.parts.allSatisfy { !requested.contains($0.url) })

        let again = try await installer.install(opened, selected: [es.id, pt.id]) { _ in }
        #expect(again.installed == [es.title] && again.new == [pt.title] && again.failed.isEmpty)
        #expect(Set(try LibronCatalog.load(from: root).resources.map(\.id)) == [es.id, pt.id])
    }

    @Test func tamperedPartIsRejectedAndNothingIsInstalled() async throws {
        let fixture = try AuthoredReaderFixture(documents: [["Un recurso."]]); defer { fixture.remove() }
        let package = try LibronPackage.create(fixture.resources[0], in: fixture.root.appendingPathComponent("Source"), backup: false)
        var responses: [URL: Data] = [:]
        let original = try entry(package, language: "es", type: "bible", partBytes: 1_000_000, responses: &responses)
        // Re-sign the part hash so only chunk authentication can catch the change.
        let part = original.archive.parts[0]
        var bytes = try #require(responses[part.url]); bytes[bytes.count / 2] ^= 0x01
        responses[part.url] = bytes
        let forged = ResourceCatalogPart(url: part.url, bytes: part.bytes, sha256: ResourcePackageInstaller.hash(bytes))
        let archive = ResourceCatalogArchive(key: original.archive.key, nonce: original.archive.nonce, chunkBytes: original.archive.chunkBytes,
                                             packedBytes: original.archive.packedBytes, encryptedBytes: original.archive.encryptedBytes,
                                             sha256: original.archive.sha256, parts: [forged])
        let entry = ResourceCatalogEntry(id: original.id, title: original.title, packageName: original.packageName, type: "bible",
                                         language: "es", languages: ["es"], hidden: false, files: original.files, archive: archive)
        let catalog = ResourceCatalog(format: "org.libron.download.catalog", schemaVersion: 3, id: "t", title: "T", resources: [entry])
        let root = fixture.root.appendingPathComponent("Library")
        let installer = ResourcePackageInstaller(root: root, cache: fixture.root.appendingPathComponent("Cache"), transport: CatalogFixtureTransport(responses))
        let result = try await installer.install(catalog, selected: [entry.id]) { _ in }
        #expect(result.failed == [entry.title] && result.new.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(entry.packageName).path))
    }

    @Test func planIncludesRequiredDependenciesFirst() throws {
        func make(_ id: String, hidden: Bool, requires: [String]? = nil) -> ResourceCatalogEntry {
            let archive = ResourceCatalogArchive(key: String(repeating: "a", count: 64), nonce: String(repeating: "b", count: 16), chunkBytes: 65_536,
                                                 packedBytes: 10, encryptedBytes: 26, sha256: String(repeating: "c", count: 64),
                                                 parts: [.init(url: URL(string: "https://files.example.com/\(id)")!, bytes: 26, sha256: String(repeating: "d", count: 64))])
            return ResourceCatalogEntry(id: id, title: id, packageName: id + ".libron", type: "bible", language: "es", languages: ["es"],
                                        hidden: hidden, requires: requires, files: [.init(path: "manifest.json", sha256: String(repeating: "e", count: 64), bytes: 1, packedBytes: 10)],
                                        archive: archive)
        }
        let catalog = ResourceCatalog(format: "org.libron.download.catalog", schemaVersion: 3, id: "x", title: "X",
                                      resources: [make("bible", hidden: false, requires: ["strong"]), make("strong", hidden: true), make("other", hidden: false)])
        try catalog.validate()
        #expect(catalog.plan(for: ["bible"]).map(\.id) == ["strong", "bible"])
        #expect(catalog.plan(for: ["other"]).map(\.id) == ["other"])
    }

    /// Live check against a published catalog: LX3_E2E_CODE=LX3.… swift test --filter ResourceCatalogV3Tests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LX3_E2E_CODE"] != nil))
    func liveCatalogInstallsSelectedLanguage() async throws {
        let text = try #require(ProcessInfo.processInfo.environment["LX3_E2E_CODE"])
        let language = ProcessInfo.processInfo.environment["LX3_E2E_LANGUAGE"] ?? "es"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("libron-lx3-live-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installer = ResourcePackageInstaller(root: root.appendingPathComponent("Library"), cache: root.appendingPathComponent("Cache"))
        let catalog = try await installer.fetchCatalog(try ResourceCatalogCode.decode(text))
        let selected = Set(catalog.resources.filter { !$0.hidden && $0.language == language }.map(\.id))
        #expect(!selected.isEmpty)
        let result = try await installer.install(catalog, selected: selected) { _ in }
        #expect(result.failed.isEmpty && !result.new.isEmpty)
        let installed = try LibronCatalog.load(from: root.appendingPathComponent("Library")).resources
        let expected = Set(catalog.plan(for: selected).map(\.id))
        #expect(Set(installed.map(\.id)) == expected)
        for resource in installed where !(catalog.resources.first { $0.id == resource.id }?.hidden ?? true) {
            let page = try await ReaderSession.read(resource, .init(ordinal: 0))
            #expect(!page.text.isEmpty)
        }
    }
}
