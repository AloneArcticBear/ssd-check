//claude
import CryptoKit
import Foundation

// Updates über GitHub: neueste Version nachsehen, laden, prüfen, App austauschen.

let releasePage = "https://github.com/AloneArcticBear/ssd-check/releases"
let releaseInfo = "https://api.github.com/repos/AloneArcticBear/ssd-check/releases/latest"
let appIdentifier = "local.ssd-check"
/// Fingerabdruck des Zertifikats aus certificate.sh. Nur damit signierte Updates werden installiert,
/// selbst wenn jemand Fremdes ein Release hochladen könnte.
let appSigner = "FF308D7C25474B7E4C968F47E63B7974E4FCCE19"

struct Release: Equatable {
    let version: String
    let download: URL
    let sha256: String
}

/// "v1.4.1" wird zu [1, 4, 1], alles andere als Zahlen und Punkte zu nil.
func versionNumbers(_ text: String) -> [Int]? {
    let parts = (text.hasPrefix("v") ? String(text.dropFirst()) : text).split(separator: ".", omittingEmptySubsequences: false)
    let numbers = parts.compactMap { part in part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil }
    return numbers.count == parts.count ? numbers : nil
}

func isNewer(_ version: String, than current: String) -> Bool {
    guard var new = versionNumbers(version), var old = versionNumbers(current) else { return false }
    while new.count < old.count { new.append(0) }
    while old.count < new.count { old.append(0) }
    return old.lexicographicallyPrecedes(new)
}

/// Liest die Antwort von GitHub. Ohne Prüfsumme oder mit fremder Adresse gibt es kein Update.
func parseRelease(_ data: Data, page: String = releasePage) -> Release? {
    struct Answer: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: String, digest: String? }
        let tag_name: String, draft: Bool, prerelease: Bool, assets: [Asset]
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: data), !answer.draft, !answer.prerelease,
          let numbers = versionNumbers(answer.tag_name) else { return nil }
    let version = numbers.map(String.init).joined(separator: ".")
    guard let asset = answer.assets.first(where: { $0.name == "SSD-Check-\(version).zip" }),
          asset.browser_download_url.hasPrefix(page + "/download/"), let url = URL(string: asset.browser_download_url),
          let digest = asset.digest, digest.hasPrefix("sha256:"), digest.count == 71 else { return nil }
    return Release(version: version, download: url, sha256: String(digest.dropFirst(7)).lowercased())
}

/// Einmal am Tag. Auch eine zurückgestellte Uhr darf die Suche nicht dauerhaft verhindern.
func updateCheckDue(last: Date?, now: Date = Date()) -> Bool {
    last.map { abs(now.timeIntervalSince($0)) > 24 * 3600 } ?? true
}

/// Grund, warum sich diese App nicht selbst austauschen kann, sonst nil.
func reasonNotToReplace(_ app: URL) -> String? {
    if app.path.contains("/AppTranslocation/") {
        return t("macOS hat die App aus Sicherheitsgründen an einem geschützten Ort gestartet. Ziehe SSD-Check im Finder in den Ordner „Programme“, öffne es dort und versuche es noch einmal.")
    }
    let files = FileManager.default
    if !files.isWritableFile(atPath: app.deletingLastPathComponent().path) || !files.isWritableFile(atPath: app.path) {
        return t("Du darfst die App an diesem Ort nicht ändern. Lade die neue Version von der Webseite.")
    }
    return nil
}

private func run(_ program: String, _ arguments: [String]) throws -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus == 0
}

/// Prüft das geladene Archiv, entpackt es und tauscht die App aus. Bis zum Austausch bleibt die alte unberührt.
func installUpdate(_ archive: Data, release: Release, app: URL, identifier: String = appIdentifier,
                   signer: String? = appSigner) throws {
    if let reason = reasonNotToReplace(app) { throw TrashProblem(reason) }
    let broken = TrashProblem(t("Die geladene Datei ist beschädigt oder nicht echt. Es wurde nichts geändert."))
    guard SHA256.hash(data: archive).map({ String(format: "%02x", $0) }).joined() == release.sha256 else { throw broken }

    let files = FileManager.default
    // Auf demselben Laufwerk wie die App, damit der Austausch in einem Schritt geht.
    let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
    defer { try? files.removeItem(at: work) }
    let zip = work.appendingPathComponent("update.zip"), folder = work.appendingPathComponent("neu")
    try archive.write(to: zip)
    guard try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path]),
          try files.contentsOfDirectory(atPath: folder.path) == ["SSD-Check.app"] else { throw broken }
    let new = folder.appendingPathComponent("SSD-Check.app")
    guard let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist")),
          info["CFBundleIdentifier"] as? String == identifier, info["CFBundleShortVersionString"] as? String == release.version,
          try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", new.path]) else { throw broken }
    if let signer {
        let rule = "-R=identifier \"\(identifier)\" and certificate leaf = H\"\(signer)\""
        guard try run("/usr/bin/codesign", ["--verify", "--strict", rule, new.path]) else { throw broken }
    }
    if let needed = info["LSMinimumSystemVersion"] as? String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        if isNewer(needed, than: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") {
            throw TrashProblem(t("Die neue Version braucht macOS %1.", needed))
        }
    }
    guard Bundle(url: new)?.executableArchitectures?.contains(NSNumber(value: currentArchitecture)) == true else {
        throw TrashProblem(t("Die neue Version läuft nicht auf dem Prozessor dieses Macs."))
    }
    _ = try files.replaceItemAt(app, withItemAt: new)
}

private var currentArchitecture: Int {
    #if arch(arm64)
    NSBundleExecutableArchitectureARM64
    #else
    NSBundleExecutableArchitectureX86_64
    #endif
}

/// Öffnet die App wieder, sobald dieses Programm beendet ist.
func reopenAfterQuit(_ app: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh",
                         String(ProcessInfo.processInfo.processIdentifier), app.path]
    try process.run()
}
