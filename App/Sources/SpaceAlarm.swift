//claude
import Foundation

/// Meldet einmal, wenn der freie Platz unter die Grenze fällt, und erst wieder, nachdem er deutlich darüber lag.
struct SpaceAlarm {
    private var warned = false

    mutating func shouldWarn(free: Int64, limit: Int64) -> Bool {
        if free >= limit + limit / 10 { warned = false }
        guard free < limit, !warned else { return false }
        warned = true
        return true
    }
}

func freeSpace(_ path: String) -> Int64? {
    (try? FileManager.default.attributesOfFileSystem(forPath: path))?[.systemFreeSize] as? Int64
}
