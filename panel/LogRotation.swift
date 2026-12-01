import Foundation

// app.log and daemon.log are launchd's stdout and stderr for the app and the
// voice daemon. install.sh moves one aside once it passes 10 MB, but only when
// install.sh runs, and an update replaces the .app without running it, so on a
// machine that updates itself neither log is ever rotated. The app checks them
// against the same limit at launch and hourly instead.
enum LogRotation {

    static let limitBytes = 10 * 1024 * 1024
    static let checkInterval: TimeInterval = 60 * 60

    static func rotateInstalledLogs() {
        for name in ["app.log", "daemon.log"] {
            rotateIfLarge("\(Bootstrap.installDir)/\(name)")
        }
    }

    // Keeps the log as `<log>.old`, as install.sh does, then empties it in
    // place. Copied rather than moved: launchd opens the file once and the
    // process keeps writing through that descriptor, so a moved log would go on
    // growing under its new name. The descriptor is opened O_APPEND, so the
    // next write after the truncate lands at the new end instead of leaving a
    // hole the size of the old file. A line written between the copy and the
    // truncate is in neither file; the handle is opened first to keep that
    // window to the copy itself, a clone on APFS.
    @discardableResult
    static func rotateIfLarge(_ path: String, limit: Int = limitBytes) -> Bool {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? Int,
              size > limit
        else { return false }
        guard let handle = FileHandle(forWritingAtPath: path) else { return false }
        defer { try? handle.close() }
        let old = path + ".old"
        try? fm.removeItem(atPath: old)
        guard (try? fm.copyItem(atPath: path, toPath: old)) != nil else { return false }
        return (try? handle.truncate(atOffset: 0)) != nil
    }
}
