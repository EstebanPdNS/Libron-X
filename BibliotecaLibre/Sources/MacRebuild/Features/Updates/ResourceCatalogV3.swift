import Foundation
import CryptoKit
import LibronixCore

// LX3: self-contained download codes for collections hosted on anonymous file hosts
// such as Catbox. The code carries a random 256-bit key and the address of an
// encrypted catalog; every resource is an independently keyed, chunk-authenticated
// stream that may be split into several uploaded parts. Hosts only ever see ciphertext.
//
// Code:     "LX3." + base64url(0x03 ‖ catalogKey[32] ‖ utf8(catalogURL) ‖ SHA256(prefix)[0..<4])
// Catalog:  "LXC3" ‖ AES-256-GCM combined(nonce ‖ ciphertext ‖ tag), AAD "libron-x/lx3/catalog"
// Resource: concat(zlib(file) for file in files), sealed in chunks of `chunkBytes`:
//           nonce = nonce8 ‖ u32be(index), AAD = "LX3C" ‖ u32be(index) ‖ u8(isLast)

struct ResourceCatalogCode: Sendable {
    static let prefix = "LX3."
    let key: SymmetricKey
    let url: URL

    static func isCatalogCode(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(prefix)
    }
    static func decode(_ text: String) throws -> Self {
        let trimmed = text.filter { !$0.isWhitespace }
        guard trimmed.hasPrefix(prefix), trimmed.count < 4_096 else { throw LibronError.invalid("Invalid download code") }
        var encoded = String(trimmed.dropFirst(prefix.count)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded), data.count > 1 + 32 + 12 + 4 else { throw LibronError.invalid("Invalid download code") }
        let body = data.prefix(data.count - 4), check = data.suffix(4)
        guard Data(SHA256.hash(data: body).prefix(4)) == check, body.first == 3 else {
            throw LibronError.invalid("The download code is incomplete or was copied incorrectly")
        }
        let keyBytes = body.dropFirst().prefix(32)
        guard let address = String(data: body.dropFirst(33), encoding: .utf8), let url = URL(string: address),
              ResourceCollectionFile.https(url), url.fragment == nil else { throw LibronError.invalid("Invalid download code") }
        return Self(key: SymmetricKey(data: keyBytes), url: url)
    }
    static func encode(key: SymmetricKey, url: URL) throws -> String {
        guard ResourceCollectionFile.https(url) else { throw LibronError.invalid("Invalid catalog URL") }
        var body = Data([3]); key.withUnsafeBytes { body.append(contentsOf: $0) }
        guard body.count == 33 else { throw LibronError.invalid("Invalid catalog key") }
        body.append(Data(url.absoluteString.utf8))
        body.append(Data(SHA256.hash(data: body).prefix(4)))
        return prefix + body.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static let catalogMagic = Data("LXC3".utf8)
    static let catalogAAD = Data("libron-x/lx3/catalog".utf8)
    func openCatalog(_ data: Data) throws -> ResourceCatalog {
        guard data.count > 4 + 28, data.prefix(4) == Self.catalogMagic else { throw LibronError.invalid("Invalid encrypted catalog") }
        let plain: Data
        do { plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(4)), using: key, authenticating: Self.catalogAAD) }
        catch { throw LibronError.invalid("The download code does not open this catalog") }
        let catalog = try JSONDecoder().decode(ResourceCatalog.self, from: plain)
        try catalog.validate()
        return catalog
    }
    static func sealCatalog(_ plain: Data, key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plain, using: key, authenticating: catalogAAD).combined else {
            throw LibronError.invalid("Could not encrypt catalog")
        }
        return catalogMagic + combined
    }
}

struct ResourceCatalogPart: Codable, Sendable, Hashable {
    let url: URL
    let bytes: Int64
    let sha256: String
}
struct ResourceCatalogArchive: Codable, Sendable {
    let key: String
    let nonce: String
    let chunkBytes: Int
    let packedBytes: Int64
    let encryptedBytes: Int64
    let sha256: String
    let parts: [ResourceCatalogPart]
    var chunkCount: Int64 { (packedBytes + Int64(chunkBytes) - 1) / Int64(chunkBytes) }
    func validate() throws {
        guard Self.hex(key, bytes: 32), Self.hex(nonce, bytes: 8), (65_536...67_108_864).contains(chunkBytes),
              packedBytes > 0, packedBytes <= 32_000_000_000, encryptedBytes == packedBytes + 16 * chunkCount,
              ResourceCollectionFile.hash(sha256), !parts.isEmpty, parts.count <= 4_096,
              parts.allSatisfy({ ResourceCollectionFile.https($0.url) && $0.bytes > 0 && $0.bytes <= 2_147_483_648 && ResourceCollectionFile.hash($0.sha256) }),
              parts.reduce(Int64(0), { $0 + $1.bytes }) == encryptedBytes else { throw LibronError.invalid("Invalid encrypted archive") }
    }
    var symmetricKey: SymmetricKey { SymmetricKey(data: Self.bytes(key)) }
    var noncePrefix: Data { Self.bytes(nonce) }
    static func hex(_ text: String, bytes: Int) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func bytes(_ hex: String) -> Data {
        var data = Data(capacity: hex.utf8.count / 2), high: UInt8?
        for c in hex.utf8 {
            let v = c <= 57 ? c - 48 : c - 87
            if let h = high { data.append(h << 4 | v); high = nil } else { high = v }
        }
        return data
    }
}
struct ResourceCatalogFile: Codable, Sendable {
    let path: String
    let sha256: String
    let bytes: Int64
    let packedBytes: Int64
}
struct ResourceCatalogEntry: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let packageName: String
    let type: String
    let language: String
    let languages: [String]
    let hidden: Bool
    var requires: [String]? = nil
    var author: String? = nil
    var originalManifestSHA: String? = nil
    let files: [ResourceCatalogFile]
    let archive: ResourceCatalogArchive
    var downloadBytes: Int64 { archive.encryptedBytes }
    var installedBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    func validate() throws {
        guard !id.isEmpty, id.utf8.count < 16_384, !id.contains("\0"), !title.isEmpty, title.utf8.count <= 4_096,
              DownloadResourceEntry.safe(packageName), !packageName.contains("/"), packageName.hasSuffix(".libron"), packageName.utf8.count <= 255,
              type.utf8.count <= 64, !language.isEmpty, language.utf8.count <= 32, languages.count <= 16,
              !files.isEmpty, files.count <= 10_000, Set(files.map(\.path)).count == files.count,
              files.contains(where: { $0.path == "manifest.json" }), installedBytes <= 32_000_000_000,
              files.allSatisfy({ DownloadResourceEntry.safe($0.path) && $0.path.utf8.count < 1_024 && ResourceCollectionFile.hash($0.sha256) &&
                                 $0.bytes >= 0 && $0.bytes <= 2_147_483_648 && $0.packedBytes > 0 && $0.packedBytes <= 2_200_000_000 }),
              files.reduce(Int64(0), { $0 + $1.packedBytes }) == archive.packedBytes,
              originalManifestSHA.map(ResourceCollectionFile.hash) ?? true, (requires?.count ?? 0) <= 64 else {
            throw LibronError.invalid("Invalid resource catalog entry")
        }
        try archive.validate()
    }
    /// The installed package already has exactly these files (the original manifest is also accepted).
    func matches(_ package: URL) throws -> Bool {
        guard let resource = try? LibronPackage.read(package).1, resource.id == id else { return false }
        for file in files {
            try Task.checkCancellation()
            let url = try ResourceDownloadPaths.member(file.path, under: package)
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let hash = try? LibronPackage.hash(url) else { return false }
            if hash != file.sha256 && !(file.path == "manifest.json" && hash == originalManifestSHA) { return false }
        }
        return true
    }
}
struct ResourceCatalogSupport: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let directory: String
    let files: [ResourceCatalogFile]
    let archive: ResourceCatalogArchive
    func validate() throws {
        guard !id.isEmpty, directory == "Setup/Fonts", !files.isEmpty, files.count <= 256,
              files.allSatisfy({ !$0.path.contains("/") && DownloadResourceEntry.safe($0.path) && ["ttf", "otf", "ttc"].contains(URL(fileURLWithPath: $0.path).pathExtension.lowercased()) &&
                                 ResourceCollectionFile.hash($0.sha256) && $0.bytes < 64 * 1_024 * 1_024 && $0.packedBytes > 0 }),
              files.reduce(Int64(0), { $0 + $1.packedBytes }) == archive.packedBytes else { throw LibronError.invalid("Invalid support files") }
        try archive.validate()
    }
}
struct ResourceCatalog: Codable, Sendable {
    let format: String
    let schemaVersion: Int
    let id: String
    let title: String
    var createdAt: String? = nil
    let resources: [ResourceCatalogEntry]
    var support: [ResourceCatalogSupport]? = nil
    func validate() throws {
        guard format == "org.libron.download.catalog", schemaVersion == 3, !id.isEmpty, !title.isEmpty,
              !resources.isEmpty, resources.count <= 50_000, Set(resources.map(\.id)).count == resources.count,
              Set(resources.map { $0.packageName.precomposedStringWithCanonicalMapping.lowercased() }).count == resources.count,
              (support?.count ?? 0) <= 8 else { throw LibronError.invalid("Invalid resource catalog") }
        let ids = Set(resources.map(\.id))
        for entry in resources {
            try entry.validate()
            guard (entry.requires ?? []).allSatisfy({ ids.contains($0) && $0 != entry.id }) else { throw LibronError.invalid("Invalid resource dependency") }
        }
        for item in support ?? [] { try item.validate() }
    }
    /// Selected visible resources plus everything they require, dependencies first.
    func plan(for selected: Set<String>) -> [ResourceCatalogEntry] {
        let byID = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) })
        var ordered: [ResourceCatalogEntry] = [], seen: Set<String> = []
        func visit(_ id: String, depth: Int) {
            guard depth < 8, !seen.contains(id), let entry = byID[id] else { return }
            seen.insert(id)
            for dependency in entry.requires ?? [] { visit(dependency, depth: depth + 1) }
            ordered.append(entry)
        }
        for entry in resources where selected.contains(entry.id) { visit(entry.id, depth: 0) }
        return ordered
    }
}

/// Sequentially reads downloaded parts as one stream and yields authenticated plaintext chunks.
struct ResourceArchiveDecryptor {
    let archive: ResourceCatalogArchive
    private var handles: [FileHandle]
    private var current = 0
    private var index: Int64 = 0
    init(archive: ResourceCatalogArchive, parts: [URL]) throws {
        self.archive = archive
        handles = try parts.map { try FileHandle(forReadingFrom: $0) }
    }
    mutating func close() { for handle in handles { try? handle.close() } }
    private mutating func read(_ count: Int) throws -> Data {
        var result = Data(capacity: count)
        while result.count < count, current < handles.count {
            let chunk = try handles[current].read(upToCount: count - result.count) ?? Data()
            if chunk.isEmpty { current += 1 } else { result.append(chunk) }
        }
        guard result.count == count else { throw LibronError.invalid("Encrypted resource is incomplete") }
        return result
    }
    /// Returns nil after the final chunk.
    mutating func next() throws -> Data? {
        guard index < archive.chunkCount else { return nil }
        let remaining = archive.packedBytes - index * Int64(archive.chunkBytes)
        let plainCount = Int(min(Int64(archive.chunkBytes), remaining))
        let sealed = try read(plainCount + 16)
        let last = index == archive.chunkCount - 1
        var counter = UInt32(index).bigEndian
        var nonce = archive.noncePrefix; nonce.append(Data(bytes: &counter, count: 4))
        var aad = Data("LX3C".utf8); aad.append(Data(bytes: &counter, count: 4)); aad.append(last ? 1 : 0)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: sealed.prefix(plainCount), tag: sealed.suffix(16))
        let plain: Data
        do { plain = try AES.GCM.open(box, using: archive.symmetricKey, authenticating: aad) }
        catch { throw LibronError.invalid("The encrypted resource could not be verified") }
        index += 1
        return plain
    }
    /// Encrypts a packed stream with the same framing; used by tests and the publishing tool.
    static func seal(_ packed: Data, key: SymmetricKey, noncePrefix: Data, chunkBytes: Int) throws -> Data {
        var output = Data(), index: UInt32 = 0, offset = 0
        let count = (packed.count + chunkBytes - 1) / chunkBytes
        while offset < packed.count {
            let end = min(packed.count, offset + chunkBytes)
            var counter = index.bigEndian
            var nonce = noncePrefix; nonce.append(Data(bytes: &counter, count: 4))
            var aad = Data("LX3C".utf8); aad.append(Data(bytes: &counter, count: 4)); aad.append(Int(index) == count - 1 ? 1 : 0)
            let box = try AES.GCM.seal(packed[offset..<end], using: key, nonce: AES.GCM.Nonce(data: nonce), authenticating: aad)
            output.append(box.ciphertext); output.append(box.tag)
            offset = end; index += 1
        }
        return output
    }
}
