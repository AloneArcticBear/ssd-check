//claude
import Darwin
import Foundation

/// Vergleicht nach einem Scan des ganzen Macs, was macOS als belegt meldet, mit dem Gefundenen.
struct SpaceCheck {
    let dataUsed: Int64     // Datenbereich: Benutzer, Programme und alles, was der Scan sehen könnte
    let system: Int64       // übriger Platz: macOS selbst, Startdateien und Auslagerung

    static func now() -> SpaceCheck? {
        guard let used = volumeUsed(dataVolume),
              let values = try? FileManager.default.attributesOfFileSystem(forPath: dataVolume),
              let free = values[.systemFreeSize] as? Int64, let total = values[.systemSize] as? Int64 else { return nil }
        return SpaceCheck(dataUsed: used, system: max(0, total - free - used))
    }

    /// Belegt, aber nicht gefunden. Kleine Abweichungen sind normal und zählen nicht.
    func missing(found: Int64) -> Int64? {
        let gap = dataUsed - found
        return gap >= max(2 * 1024 * MB, dataUsed / 50) ? gap : nil
    }
}

/// Belegter Platz nur dieses Volumes, ohne die anderen auf derselben SSD.
func volumeUsed(_ path: String) -> Int64? {
    var request = attrlist()
    request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    request.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
    // Antwort: 4 Byte Länge, danach ohne Lücke die 8 Byte große Zahl.
    var answer = [UInt8](repeating: 0, count: 12)
    guard getattrlist(path, &request, &answer, answer.count, 0) == 0 else { return nil }
    return answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
}
