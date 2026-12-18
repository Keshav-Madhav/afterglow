// Afterglow's update signing (Ed25519, CryptoKit). The release workflow signs each release's update.json with the
// private key (the AFTERGLOW_UPDATE_KEY secret); the app ships the public half (Updater.publicKey in
// Sources/Update.swift) and installs only an update that verifies against it. Tidewall checks the same signature, with
// the same public key, before it installs Afterglow for you. This is what keeps updates safe without an Apple Developer ID.
//
//   swift tools/update-sign.swift keygen <private-key-file>      → writes a new private key there (mode 600, never
//                                                                  printed) and prints the public key. Do this ONCE, ever
//   AFTERGLOW_UPDATE_KEY=<base64 private> swift tools/update-sign.swift sign <zip> <version> <url> <notes-file>
//                                                                → prints update.json
//   swift tools/update-sign.swift verify <zip> <update.json> <base64 public>   → checks a signed release
//   swift tools/update-sign.swift public <private-key-file>      → prints the key's public half (to compare with the app's)
//
// The signature covers every field the app acts on: the version, the zip's SHA-256 and size, the minimum macOS and the
// notes (by their SHA-256), after the line "afterglow-update-v1", so nothing signed for another purpose (Tidewall's own
// updates use "tidewall-update-v1") can pass as an Afterglow release. The URL isn't signed: another URL only fetches a
// file whose hash won't match. Sources/Update.swift (Release.message) builds the same message.
import CryptoKit
import Foundation

func die(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }
func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }
func sha256(_ path: String) -> String {
  guard let h = FileHandle(forReadingAtPath: path) else { die("can't read \(path)") }
  var hasher = SHA256()
  while case let d = h.readData(ofLength: 1 << 20), !d.isEmpty { hasher.update(data: d) }
  return hex(hasher.finalize())
}
func size(_ path: String) -> Int { (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0 }
func message(_ version: String, _ sha: String, _ size: Int, _ minOS: String, _ notes: String) -> Data {
  Data("afterglow-update-v1\n\(version)\n\(sha.lowercased())\n\(size)\n\(minOS)\n\(hex(SHA256.hash(data: Data(notes.utf8))))".utf8)
}
let minOS = "15.0"
let a = CommandLine.arguments
switch a.count > 1 ? a[1] : "" {
case "keygen":
  guard a.count == 3 else { die("usage: keygen <private-key-file>") }
  let path = (a[2] as NSString).expandingTildeInPath, fm = FileManager.default
  guard !fm.fileExists(atPath: path) else { die("\(path) exists. A new key would strand every copy that trusts the old one.") }
  try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  let k = Curve25519.Signing.PrivateKey()
  umask(0o077)
  guard fm.createFile(atPath: path, contents: Data((k.rawRepresentation.base64EncodedString() + "\n").utf8), attributes: [.posixPermissions: 0o600]) else { die("can't write \(path)") }
  print("private key: \(path) (mode 600; keep a backup somewhere safe, never in the repo)")
  print("public key:  \(k.publicKey.rawRepresentation.base64EncodedString())")
case "sign":
  guard a.count == 6 else { die("usage: sign <zip> <version> <url> <notes-file>") }
  guard let b64 = ProcessInfo.processInfo.environment["AFTERGLOW_UPDATE_KEY"], let raw = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)),
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { die("AFTERGLOW_UPDATE_KEY missing or invalid") }
  let (zip, version, url) = (a[2], a[3], a[4]), sha = sha256(zip), n = size(zip)
  guard n > 0 else { die("\(zip) is empty") }
  let notes = ((try? String(contentsOfFile: a[5], encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  let sig = try! key.signature(for: message(version, sha, n, minOS, notes)).base64EncodedString()
  let o: [String: Any] = ["version": version, "url": url, "sha256": sha, "size": n, "signature": sig, "minimumSystemVersion": minOS,
                          "notes": notes, "published": ISO8601DateFormatter().string(from: Date())]
  print(String(data: try! JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
case "verify":
  guard a.count == 5, let j = try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[3]))) as? [String: Any],
        let version = j["version"] as? String, let sha = j["sha256"] as? String, let sig = (j["signature"] as? String).flatMap({ Data(base64Encoded: $0) }),
        let n = (j["size"] as? NSNumber)?.intValue, let os = j["minimumSystemVersion"] as? String, let notes = j["notes"] as? String,
        let pubRaw = Data(base64Encoded: a[4]), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pubRaw) else { die("usage: verify <zip> <update.json> <public>") }
  guard sha256(a[2]) == sha.lowercased() else { die("sha256 mismatch") }
  guard size(a[2]) == n else { die("size mismatch") }
  guard pub.isValidSignature(sig, for: message(version, sha, n, os, notes)) else { die("BAD signature") }
  print("ok: \(version) \(sha)")
case "public":
  guard a.count == 3, let text = try? String(contentsOfFile: (a[2] as NSString).expandingTildeInPath, encoding: .utf8),
        let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { die("usage: public <private-key-file> (a key keygen wrote)") }
  print(key.publicKey.rawRepresentation.base64EncodedString())
default: die("usage: keygen | sign | verify | public")
}
