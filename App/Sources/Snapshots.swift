//claude
import Foundation

/// Liest aus "com.apple.TimeMachine.2026-12-30-142807.local", wann der Schnappschuss entstand.
func parseSnapshots(_ text: String, zone: TimeZone = .current) -> [Date] {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = zone
    format.dateFormat = "yyyy-MM-dd-HHmmss"
    return text.split(separator: "\n").compactMap { line in
        guard line.hasPrefix("com.apple.TimeMachine."), line.hasSuffix(".local") else { return nil }
        return format.date(from: String(line.dropFirst(22).dropLast(6)))
    }.sorted(by: >)
}

/// Lokale Schnappschüsse der eingebauten SSD, neueste zuerst. Nil, wenn macOS keine Auskunft gibt.
func localSnapshots() -> [Date]? {
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
    process.arguments = ["listlocalsnapshots", "/"]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? parseSnapshots(String(decoding: data, as: UTF8.self)) : nil
}
