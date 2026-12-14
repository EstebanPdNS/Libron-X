// LX3 publishing crypto, byte-compatible with Sources/MacRebuild/Features/Updates/ResourceCatalogV3.swift.
// Keys arrive through the environment (never argv). Compiled by publish-catbox-catalog.py.
//
//   LX3_KEY=hex LX3_NONCE=hex16 LX3_CHUNK=n lx3-crypto seal-stream  INPUT OUTPUT
//   LX3_KEY=hex LX3_NONCE=hex16 LX3_CHUNK=n lx3-crypto open-stream  INPUT OUTPUT   (verification)
//   LX3_KEY=hex                             lx3-crypto seal-catalog INPUT OUTPUT
//   LX3_KEY=hex                             lx3-crypto open-catalog INPUT OUTPUT   (verification)
//   LX3_KEY=hex                             lx3-crypto code URL
import Foundation
import CryptoKit

func fail(_ message: String) -> Never { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1) }
func hexBytes(_ text: String, _ count: Int) -> Data {
    let utf8 = Array(text.utf8)
    guard utf8.count == count * 2 else { fail("Invalid hex value") }
    var out = Data(capacity: count)
    for i in stride(from: 0, to: utf8.count, by: 2) {
        guard let byte = UInt8(String(decoding: utf8[i...i+1], as: UTF8.self), radix: 16) else { fail("Invalid hex value") }
        out.append(byte)
    }
    return out
}
let env = ProcessInfo.processInfo.environment
let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: lx3-crypto seal-stream|open-stream|seal-catalog|open-catalog|code …") }
guard let keyHex = env["LX3_KEY"] else { fail("LX3_KEY is required") }
let key = SymmetricKey(data: hexBytes(keyHex, 32))
let catalogMagic = Data("LXC3".utf8), catalogAAD = Data("libron-x/lx3/catalog".utf8)

func streamParameters() -> (Data, Int) {
    guard let nonce = env["LX3_NONCE"], let chunk = env["LX3_CHUNK"].flatMap(Int.init), (65_536...67_108_864).contains(chunk) else {
        fail("LX3_NONCE and LX3_CHUNK are required")
    }
    return (hexBytes(nonce, 8), chunk)
}
func frame(_ index: UInt32, last: Bool, prefix: Data) -> (AES.GCM.Nonce, Data) {
    var counter = index.bigEndian
    var nonce = prefix; nonce.append(Data(bytes: &counter, count: 4))
    var aad = Data("LX3C".utf8); aad.append(Data(bytes: &counter, count: 4)); aad.append(last ? 1 : 0)
    return (try! AES.GCM.Nonce(data: nonce), aad)
}
func fileSize(_ path: String) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? -1
}
func openOutput(_ path: String) -> FileHandle {
    FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
    guard let handle = FileHandle(forWritingAtPath: path) else { fail("Cannot write \(path)") }
    return handle
}

switch args[1] {
case "seal-stream", "open-stream":
    guard args.count == 4, let input = FileHandle(forReadingAtPath: args[2]) else { fail("Cannot read input") }
    let (prefix, chunk) = streamParameters()
    let sealing = args[1] == "seal-stream"
    let total = fileSize(args[2])
    let plainTotal = sealing ? total : -1
    let output = openOutput(args[3])
    var index: UInt32 = 0, consumed = 0
    if sealing {
        let count = (plainTotal + chunk - 1) / chunk
        guard count > 0 else { fail("Empty stream") }
        while let data = try input.read(upToCount: chunk), !data.isEmpty {
            consumed += data.count
            let (nonce, aad) = frame(index, last: Int(index) == count - 1, prefix: prefix)
            let box = try AES.GCM.seal(data, using: key, nonce: nonce, authenticating: aad)
            try output.write(contentsOf: box.ciphertext); try output.write(contentsOf: box.tag)
            index += 1
        }
        guard consumed == plainTotal, Int(index) == count else { fail("Input changed while sealing") }
    } else {
        // Encrypted total = plain + 16 per chunk; recover chunk count from it.
        let count = (total + chunk + 16 - 1) / (chunk + 16)
        while let data = try input.read(upToCount: chunk + 16), !data.isEmpty {
            guard data.count > 16 else { fail("Truncated stream") }
            let (nonce, aad) = frame(index, last: Int(index) == count - 1, prefix: prefix)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: data.prefix(data.count - 16), tag: data.suffix(16))
            try output.write(contentsOf: try AES.GCM.open(box, using: key, authenticating: aad))
            index += 1
        }
        guard Int(index) == count else { fail("Unexpected chunk count") }
    }
    try output.close()
case "seal-catalog":
    guard args.count == 4, let plain = FileManager.default.contents(atPath: args[2]) else { fail("Cannot read input") }
    guard let combined = try AES.GCM.seal(plain, using: key, authenticating: catalogAAD).combined else { fail("Seal failed") }
    let output = openOutput(args[3]); try output.write(contentsOf: catalogMagic + combined); try output.close()
case "open-catalog":
    guard args.count == 4, let data = FileManager.default.contents(atPath: args[2]), data.prefix(4) == catalogMagic else { fail("Invalid catalog") }
    let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(4)), using: key, authenticating: catalogAAD)
    let output = openOutput(args[3]); try output.write(contentsOf: plain); try output.close()
case "code":
    guard args.count == 3, let url = URL(string: args[2]), url.scheme == "https", url.host != nil else { fail("An https URL is required") }
    var body = Data([3]) + hexBytes(keyHex, 32) + Data(url.absoluteString.utf8)
    body.append(Data(SHA256.hash(data: body).prefix(4)))
    let code = "LX3." + body.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    print(code)
default:
    fail("Unknown command")
}
