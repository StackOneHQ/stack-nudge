import AppKit
import CryptoKit
import Foundation
import SwiftUI

// Phase of the auto-update flow. Drives the progress UI in UpdatingView.
// Updated in-place from Swift as each step of the download/swap pipeline
// completes — no longer driven by a shell runner's STAGE markers.
enum UpdatePhase: String {
    case idle
    case fetching       // GET the channel's release (UpdateChannel.releaseURL)
    case downloading    // streaming the .tar.gz
    case verifying      // SHA256 check
    case extracting     // tar -xzf
    case installing     // atomic swap + launchctl kickstart
    case done
    case failed
}

extension UpdatePhase {
    var label: String {
        switch self {
        case .idle:        return "Preparing…"
        case .fetching:    return "Fetching release…"
        case .downloading: return "Downloading update…"
        case .verifying:   return "Verifying checksum…"
        case .extracting:  return "Extracting…"
        case .installing:  return "Installing…"
        case .done:        return "Restarting stack-nudge…"
        case .failed:      return "Update failed"
        }
    }

    var step: Int {
        switch self {
        case .idle:        return 0
        case .fetching:    return 1
        case .downloading: return 2
        case .verifying:   return 3
        case .extracting:  return 4
        case .installing:  return 5
        case .done, .failed: return 6
        }
    }

    static let totalSteps: Int = 6
}

// Click-to-update flow: download the latest signed/notarized artifact from
// GitHub Releases, verify its sha256, atomic-swap the existing bundle, kick
// launchd → new bundle starts. No shell runner, no source clone, no rebuild
// — the artifact is already what we want.
//
// On success we write /tmp/stack-nudge-update-status.json before triggering
// the relaunch, so the new bundle picks up the "Updated to vX.Y.Z" welcome
// view on its first launch.
final class Updater {

    static let statusPath = "/tmp/stack-nudge-update-status.json"

    private weak var nav: PanelNav?
    private let session: URLSession
    // Working directory under updatesRoot for the current run.
    // Holds the downloaded tarball and the extracted .app until the swap
    // moves the .app into ~/Applications/; cleanupTempDir() recycles it on
    // both success and failure (run() defers the call).
    private var tmpDir: URL?

    init(nav: PanelNav) {
        self.nav = nav
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest  = 30
        cfg.timeoutIntervalForResource = 1800  // bundle is ~200 MB; allow up to 30 min
        self.session = URLSession(configuration: cfg)
    }

    // Kicks off the update on a background queue. Returns immediately;
    // progress flows back via nav.updaterPhase / nav.updaterLog.
    func run() {
        guard let nav else { return }
        // Read here, on main, before the work moves off it.
        let channel = nav.updateChannel
        DispatchQueue.main.async {
            nav.updaterPhase = .idle
            nav.updaterLog = ""
            nav.mode = .updating
        }

        // Wipe any prior status file so the new bundle doesn't see stale
        // success/failure from a previous run.
        try? FileManager.default.removeItem(atPath: Self.statusPath)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            // Sweep accumulated debris from past runs (failed updates, force-
            // quit mid-update) so /tmp doesn't grow without bound. Cheap —
            // we only touch our own UUID-namespaced directories.
            Self.sweepStaleTempDirs()
            // The defer fires before the closure exits, which is before
            // scheduleAutoQuit's delayed terminate; the .app has already
            // been moved out to ~/Applications/ by then, so we're only
            // recycling the tarball and the empty tmpdir shell.
            defer { self.cleanupTempDir() }
            do {
                try self.performUpdate(channel: channel)
            } catch {
                self.fail(error)
            }
        }
    }

    // Remove the current run's tmpdir (downloaded tarball + any leftover
    // extracted files). Idempotent: no-op when tmpDir is nil or already
    // gone. Called from run()'s defer block so both success and failure
    // paths converge here.
    private func cleanupTempDir() {
        guard let dir = tmpDir else { return }
        try? FileManager.default.removeItem(at: dir)
        tmpDir = nil
    }

    // Every run's working directory lives in here, one UUID-named folder each.
    // A folder of our own rather than siblings in NSTemporaryDirectory(): the
    // sweep below used to list the whole temp dir to find them, and on a Mac
    // where test suites had left 400k entries there that listing took
    // minutes, with the update screen sat on "Preparing…" the whole time.
    static func updatesRoot(temp: String = NSTemporaryDirectory()) -> URL {
        URL(fileURLWithPath: temp).appendingPathComponent("stack-nudge-updates", isDirectory: true)
    }

    // Recycle any working directory left behind by a prior run that crashed,
    // was force-quit, or failed before our defer-cleanup landed. Only ever
    // lists updatesRoot, so its cost doesn't depend on what else is in the
    // temp dir. Folders from versions before updatesRoot sit directly in the
    // temp dir and are left to macOS's own temp cleanup.
    static func sweepStaleTempDirs(root: URL = updatesRoot()) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: root,
                                                        includingPropertiesForKeys: nil)
        else { return }
        for entry in entries {
            try? fm.removeItem(at: entry)
        }
    }

    // MARK: - Pipeline

    private func performUpdate(channel: UpdateChannel) throws {
        // 1. Resolve which artifact to download.
        setPhase(.fetching)
        appendLog("Fetching release manifest…")
        let arch = currentArch()
        let release = try fetchRelease(channel: channel, arch: arch)
        appendLog("Latest \(channel == .nightly ? "nightly" : "release"): v\(release.version)")

        // Anchored at both ends. `contains` matched anywhere in the name, and
        // this release also carries extension packages — so an extension whose
        // version embedded "-macos-arm64.tar.gz" produced a name that matched,
        // with a valid sidecar of its own, and first(where:) took whichever
        // uploaded first. That silently pinned every user's updates forever.
        guard let asset = release.assets.first(where: {
            $0.name.hasPrefix("stack-nudge-")
                && $0.name.hasSuffix("-macos-\(arch).tar.gz")
        }) else {
            throw UpdateError.noArtifactForArch(arch: arch)
        }
        let shaAsset = release.assets.first {
            $0.name == "\(asset.name).sha256"
        }
        appendLog("Selected artifact: \(asset.name) (\(byteCount(asset.size)))")

        // 2. Download the .tar.gz.
        setPhase(.downloading)
        let tarballURL = try downloadAsset(url: asset.downloadURL,
                                          expectedSize: asset.size)
        appendLog("Downloaded to \(tarballURL.path)")

        // 3. Verify checksum. Every release publishes a .sha256 sidecar
        //    (release.yml), so a missing one means a tampered or incomplete
        //    release — refuse rather than install an unverified artifact.
        guard let sha = shaAsset else {
            throw UpdateError.checksumSidecarMissing(assetName: asset.name)
        }
        setPhase(.verifying)
        try verifyChecksum(tarballURL: tarballURL,
                           shaAssetURL: sha.downloadURL,
                           assetName: asset.name)
        appendLog("Checksum OK")

        // 4. Extract.
        setPhase(.extracting)
        let extractedAppURL = try extractTarball(tarballURL)
        appendLog("Extracted to \(extractedAppURL.path)")

        // 5. Strip quarantine xattr so the new bundle doesn't trigger
        //    Gatekeeper "downloaded from the internet" prompts.
        try stripQuarantine(at: extractedAppURL)

        // 6. Atomic swap into ~/Applications/.
        setPhase(.installing)
        let installedURL = try atomicSwap(extractedAppURL: extractedAppURL)
        appendLog("Installed to \(installedURL.path)")

        // 7. Write status file so the next launch surfaces the welcome view.
        try writeStatusFile(state: "success", version: release.version, error: nil)

        // 7b. Point the launch agents at the bundle we just installed, before
        //     anything asks launchd to start from them. See
        //     Bootstrap.retargetLaunchAgentOnDisk for the two ways they come
        //     to point elsewhere. Best-effort and non-throwing: a plist we
        //     can't rewrite leaves things exactly as they were before.
        //
        //     Takes `installedURL` from the swap rather than a constant, so
        //     it can't be moved above the swap (where the new bundle doesn't
        //     exist yet, every existence check fails, and the fix silently
        //     does nothing) without failing to compile.
        //
        //     The app agent also gets crash-only KeepAlive on disk. A plist
        //     old enough to need retargeting predates #106, and its own fix
        //     lives in the same gated migration that never ran. The retired
        //     job (see restartSequence) is reloaded from this file at next
        //     login; left as `true`, the new bundle's first-launch migration
        //     would unload/load it and RunAtLoad would start a second copy.
        let retargeted = Bootstrap.retargetAgentsAfterUpdate(
            toBundle: installedURL.path, agentsDir: Bootstrap.launchAgentsDir,
            venvSymlinkPath: Bootstrap.venvSymlinkPath)
        for label in retargeted.sorted() {
            appendLog("Launch agent \(label) now points at \(installedURL.path)")
        }

        // 8. Restart. Try launchctl first (handles cases where a launchd
        //    agent is loaded and will respawn us), then explicitly launch
        //    the new bundle via NSWorkspace — this covers users who never
        //    went through Bootstrap install, never have the panel plist,
        //    or whose currently-running process is from a different path
        //    than ~/Applications/ (e.g. a dev build still in the picture).
        //    Without the explicit launch, kickstart silently fails and
        //    the auto-quit kills the panel with nothing to restart it.
        //
        //    The two kickstarts are best-effort and bounded (see runBounded).
        //    They must not be able to gate the two calls below them, which
        //    are what actually restarts stack-nudge: in #205 an unbounded
        //    kickstart sat here forever and the panel never relaunched, never
        //    quit, and sat on "Restarting stack-nudge…" until the user
        //    quit it by hand. Nothing on this path throws for the same
        //    reason — a thrown error would route to fail() and strand the
        //    user on the progress screen with the new bundle already on disk.
        Self.restartSequence(
            retargeted: retargeted,
            announce: { [weak self] in
                self?.setPhase(.done)
                self?.appendLog("Restarting…")
            },
            kickstart: { [weak self] label in
                self?.kickstartLaunchd(label) ?? .failedToStart("updater went away")
            },
            reload: { [weak self] label in
                self?.reloadLaunchAgent(label) ?? .failedToStart("updater went away")
            },
            relaunch: { [weak self] in self?.relaunchInstalledBundle() },
            quit:     { [weak self] retiring in self?.scheduleAutoQuit(retiring: retiring) })
    }

    // The restart, with its side effects injected.
    //
    // This exists as a seam for one assertion: `relaunch` and `quit` run
    // whatever the kickstarts return. That is the whole of #205 — a kickstart
    // sat in front of those two calls and never came back — and without a
    // seam the only thing protecting it is a comment. A refactor that gates
    // the relaunch on `.exited(0)`, or routes a `.timedOut` through `fail()`,
    // reproduces the bug exactly while every other test stays green.
    //
    // On the order, since the obvious question is why the best-effort kicks
    // go first. The original answer given here was that relaunching first
    // would cut the daemon kickstart short and lose #124 — that was wrong,
    // and measurement killed it: launchd owns the respawn, so a kickstart
    // interrupted at 10ms still restarts its job. Nor does the order protect
    // #124 anyway, because a *successful* app-label `kickstart -k` kills
    // this process before the daemon line is ever reached.
    //
    // What survives is smaller and honest: relaunching first would mean a
    // `createsNewApplicationInstance` launch AND a launchd respawn of the
    // same app, briefly putting three icons in the menu bar. With the
    // timeout at 2s that trade buys at most ~4s, so it isn't worth a visible
    // glitch — but if these calls ever grow teeth again, reorder rather than
    // re-deriving the old reason.
    //
    // The daemon kick itself is #124: a long-running `stackvox serve` job
    // that otherwise keeps running the pre-update engine until next login.
    // `announce` is inside the seam on purpose. With the phase/log lines left
    // at the call site, a throwing call inserted between them and this
    // function would reproduce #205 while the test below stayed green —
    // the seam only protects what it actually contains.
    //
    // `retargeted` names the agents whose plists were just re-pointed on
    // disk. launchd still holds the OLD definition for those, and acting on
    // it is worse than not acting:
    //
    //   - App agent: never kicked. `kickstart -k` on the stale definition
    //     either hangs on a program the update removed (#205) or, if the old
    //     bundle is still there, kills us and relaunches the PREVIOUS
    //     version, so Settings offers the update again and every update
    //     repeats. It is not reloaded from here either — by choice, not
    //     because it can't be. Two launchctl calls from this process can't do
    //     it (if we are the job, the first kills us), but a single child
    //     process can: Foundation's Process gives it its own process group,
    //     and review measured one completing bootout + bootstrap. It isn't
    //     chosen because launchd can't adopt a running process, so the
    //     reload's RunAtLoad and our NSWorkspace relaunch can't both happen
    //     without two panels, and of the two launchers the relaunch fails
    //     safer: the new version is already running before anything
    //     destructive. The cost is that launchd doesn't manage the panel
    //     until next login, which reads the corrected file. Until then the stale definition
    //     is inert — nothing kicks it, our clean exit doesn't trip
    //     KeepAlive's crash-only respawn, and notify.sh relaunches by
    //     bundle path with `open`, not through launchd.
    //   - Daemon agent: reloaded rather than kicked. We are never the
    //     daemon's process, so unload/load is safe here, and it is the only
    //     way to start the daemon from the new path — #124's restart,
    //     delivered by other means.
    //
    // The stale app job is not inert if it says `KeepAlive: true`, which a
    // plist old enough to need retargeting usually does: launchd restarts
    // such a job on ANY exit, including our clean quit (measured — runs
    // went 1→2 after `exit 0`). Since the old bundle is no longer deleted,
    // that restart would launch the previous version next to the new one.
    // So `quit` is handed the app label to retire: boot the job out of
    // launchd as the last act. If we are that job, bootout kills us — fine,
    // we were quitting — and the job is gone, so nothing restarts it
    // (measured). The corrected plist loads at next login.
    static func restartSequence(retargeted: Set<String>,
                                announce: () -> Void,
                                kickstart: (String) -> LaunchctlOutcome,
                                reload: (String) -> LaunchctlOutcome,
                                relaunch: () -> Void,
                                quit: (_ retiring: String?) -> Void) {
        announce()
        if !retargeted.contains(Bootstrap.appLabel) {
            _ = kickstart(Bootstrap.appLabel)
        }
        if retargeted.contains(Bootstrap.daemonLabel) {
            _ = reload(Bootstrap.daemonLabel)
        } else {
            _ = kickstart(Bootstrap.daemonLabel)   // pick up the engine the swap installed
        }
        relaunch()
        quit(retargeted.contains(Bootstrap.appLabel) ? Bootstrap.appLabel : nil)
    }

    // Unload and reload one agent from its plist, both bounded. Only for
    // agents this process cannot be — see restartSequence.
    //
    // bootout/bootstrap rather than unload/load: `load` exits 0 even when it
    // fails — measured against a nonexistent plist and an already-loaded
    // one — so a check on its status could never fire. `bootstrap` reports
    // both (exit 5).
    @discardableResult
    private func reloadLaunchAgent(_ label: String) -> LaunchctlOutcome {
        let domain = "gui/\(getuid())"
        let plist = "\(Bootstrap.launchAgentsDir)/\(label).plist"
        // Exit 3 when not loaded; harmless, the bootstrap below still runs.
        _ = Self.runBounded("/bin/launchctl", ["bootout", "\(domain)/\(label)"],
                            timeout: Self.kickstartTimeout)
        // Wait for the old job to be GONE before bootstrapping. bootout can be
        // abandoned at its timeout while launchd is still tearing the job down
        // (it blocks until the process exits, ~6s for a job slow to honour
        // SIGTERM, measured in review). A bootstrap inside that window fails
        // with 5, the teardown then finishes, and the daemon stays down until
        // next login. Polling the job's presence asks the question directly,
        // where retrying bootstrap only guesses at how long to keep asking.
        let gone = Date().addingTimeInterval(Self.daemonTeardownBudget)
        while Date() < gone,
              Self.runBounded("/bin/launchctl", ["print", "\(domain)/\(label)"],
                              timeout: Self.kickstartTimeout) == .exited(0) {
            Thread.sleep(forTimeInterval: 0.25)
        }
        let outcome = Self.runBounded("/bin/launchctl", ["bootstrap", domain, plist],
                                      timeout: Self.kickstartTimeout)
        if outcome != .exited(0) {
            appendLog("launchctl bootstrap \(label): \(outcome) (non-fatal; loads at next login)")
        }
        return outcome
    }

    private func relaunchInstalledBundle() {
        let url = URL(fileURLWithPath: Self.installedAppPath)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        // newInstance=true bypasses the running-instance check so the new
        // bundle starts even when an old process at a different path is
        // still alive (it'll be killed by scheduleAutoQuit shortly after).
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { [weak self] _, error in
            if let error {
                self?.appendLog("relaunch via NSWorkspace failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Release manifest

    private struct ReleaseInfo {
        let version: String
        let assets: [Asset]
    }
    private struct Asset {
        let name: String
        let size: Int
        let downloadURL: URL
    }

    private func fetchRelease(channel: UpdateChannel, arch: String) throws -> ReleaseInfo {
        // Fall back to gh CLI for private-repo dev cycles (same pattern as
        // UpdateChecker's poller).
        guard let json = httpFetchJSON(channel.releaseURL) ?? ghFetchJSON(channel.releaseGHPath) else {
            throw UpdateError.releaseFetchFailed
        }
        let release = try parseRelease(json)
        // A nightly's tag is just "nightly": what it is comes from this arch's
        // artifact, the same reading UpdateChecker made when it offered it.
        guard channel == .nightly else { return release }
        guard let build = BuildVersion.offered(by: json, channel: .nightly, arch: arch) else {
            throw UpdateError.noArtifactForArch(arch: arch)
        }
        return ReleaseInfo(version: build.string, assets: release.assets)
    }

    private func parseRelease(_ json: [String: Any]) throws -> ReleaseInfo {
        guard let tag = json["tag_name"] as? String else {
            throw UpdateError.malformedReleaseJSON("tag_name missing")
        }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assetsRaw = (json["assets"] as? [[String: Any]]) ?? []
        let assets: [Asset] = assetsRaw.compactMap {
            guard let name = $0["name"] as? String,
                  let size = $0["size"] as? Int,
                  let urlStr = $0["browser_download_url"] as? String,
                  let url = URL(string: urlStr) else { return nil }
            return Asset(name: name, size: size, downloadURL: url)
        }
        guard !assets.isEmpty else {
            throw UpdateError.malformedReleaseJSON("no assets attached to release")
        }
        return ReleaseInfo(version: version, assets: assets)
    }

    // Unauthenticated GitHub API call (public repo path). Returns nil on
    // 404 / 5xx so the caller can fall back to gh.
    private func httpFetchJSON(_ url: URL) -> [String: Any]? {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("stack-nudge",                  forHTTPHeaderField: "User-Agent")
        let semaphore = DispatchSemaphore(value: 0)
        var result: [String: Any]?
        session.dataTask(with: request) { data, response, _ in
            defer { semaphore.signal() }
            let http = response as? HTTPURLResponse
            guard let data, http?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }
            result = json
        }.resume()
        semaphore.wait()
        return result
    }

    // gh CLI fallback for private repos. Mirrors UpdateChecker.fetchViaGH.
    private func ghFetchJSON(_ apiPath: String) -> [String: Any]? {
        guard let ghPath = ProcessOutput.gh() else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: ghPath)
        task.arguments = ["api", apiPath]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do { try task.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json
    }

    // MARK: - Download

    // Downloads the asset via a regular dataTask + writes to disk. We use
    // dataTask (not downloadTask) because URLSession's authenticated-redirect
    // handling for GitHub's release CDN is fiddly, and the bundle size at
    // 200-ish MB is comfortably in-memory on modern Macs.
    private func downloadAsset(url: URL, expectedSize: Int) throws -> URL {
        var request = URLRequest(url: url)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("stack-nudge",              forHTTPHeaderField: "User-Agent")

        let semaphore = DispatchSemaphore(value: 0)
        var resultData: Data?
        var taskError: Error?
        let task = session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error { taskError = error; return }
            let http = response as? HTTPURLResponse
            guard let data, http?.statusCode == 200 else {
                taskError = UpdateError.downloadHTTP(status: http?.statusCode ?? 0)
                return
            }
            resultData = data
        }
        task.resume()
        semaphore.wait()

        if let taskError { throw taskError }
        guard let data = resultData else {
            throw UpdateError.downloadHTTP(status: 0)
        }
        if expectedSize > 0, data.count != expectedSize {
            throw UpdateError.downloadSizeMismatch(expected: expectedSize, got: data.count)
        }

        // Write to a stable temp path so the rest of the pipeline can run
        // tar/xattr against it.
        let dir = Self.updatesRoot().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir,
                                                withIntermediateDirectories: true)
        // Record on the instance so cleanupTempDir() can recycle it once
        // performUpdate() returns (success or failure).
        self.tmpDir = dir
        let dest = dir.appendingPathComponent("stack-nudge.tar.gz")
        try data.write(to: dest)
        return dest
    }

    // MARK: - Verify

    private func verifyChecksum(tarballURL: URL,
                                shaAssetURL: URL,
                                assetName: String) throws {
        // The .sha256 sidecar is small (~64 bytes); reuse the JSON fetch
        // session for it via a plain dataTask. Body format: "<hex>  <name>".
        var request = URLRequest(url: shaAssetURL)
        request.setValue("text/plain",  forHTTPHeaderField: "Accept")
        request.setValue("stack-nudge", forHTTPHeaderField: "User-Agent")
        let semaphore = DispatchSemaphore(value: 0)
        var expectedHex: String?
        var fetchError: Error?
        session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error { fetchError = error; return }
            let http = response as? HTTPURLResponse
            guard let data, http?.statusCode == 200,
                  let body = String(data: data, encoding: .utf8) else {
                fetchError = UpdateError.checksumFetchFailed
                return
            }
            // Take the first whitespace-separated token.
            expectedHex = body
                .split(whereSeparator: { $0.isWhitespace })
                .first
                .map(String.init)
        }.resume()
        semaphore.wait()
        if let err = fetchError { throw err }
        guard let expectedHex else { throw UpdateError.checksumFetchFailed }

        let data = try Data(contentsOf: tarballURL)
        let digest = SHA256.hash(data: data)
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()
        if actualHex.lowercased() != expectedHex.lowercased() {
            throw UpdateError.checksumMismatch(expected: expectedHex, actual: actualHex,
                                               assetName: assetName)
        }
    }

    // MARK: - Extract + filesystem

    private func extractTarball(_ tarballURL: URL) throws -> URL {
        let workDir = tarballURL.deletingLastPathComponent()
        // stderr goes to a file, not a Pipe read after waitUntilExit() — that
        // ordering is the textbook deadlock: a tar chatty enough to fill the
        // pipe buffer blocks on write() before we ever reach the read, and
        // the panel hangs on "Extracting…". A file has no such buffer, and we
        // still get the text for the error message.
        let errLog = workDir.appendingPathComponent("tar-stderr.log")
        FileManager.default.createFile(atPath: errLog.path, contents: nil)
        let errHandle = try FileHandle(forWritingTo: errLog)
        let outcome = Self.runBounded("/usr/bin/tar",
                                      ["-xzf", tarballURL.path, "-C", workDir.path],
                                      timeout: Self.extractTimeout,
                                      standardError: errHandle)
        try? errHandle.close()
        let stderrText = (try? String(contentsOf: errLog, encoding: .utf8)) ?? ""
        switch outcome {
        case .exited(0):
            break
        case .exited:
            throw UpdateError.extractFailed(stderr: stderrText)
        case .killedBySignal(let signal):
            throw UpdateError.extractFailed(
                stderr: "tar killed by signal \(signal). \(stderrText)")
        case .timedOut:
            throw UpdateError.extractFailed(
                stderr: "tar timed out after \(Int(Self.extractTimeout))s. \(stderrText)")
        case .failedToStart(let message):
            throw UpdateError.extractFailed(stderr: message)
        }
        // Find the extracted .app — tarball wraps StackNudge.app at the top level.
        let contents = try FileManager.default
            .contentsOfDirectory(at: workDir,
                                 includingPropertiesForKeys: nil)
        guard let appURL = contents.first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.extractFailed(stderr: "no .app in tarball")
        }
        return appURL
    }

    private func stripQuarantine(at url: URL) throws {
        // Bounded, and through /dev/null rather than a Pipe nobody reads.
        // `xattr -dr` walks a freshly extracted ~200MB bundle and prints a
        // line per failure; once that filled the pipe buffer the child
        // blocked on write() while we blocked on it, and the panel hung on
        // "Installing…" — worse than the hang this PR is named for, because
        // this runs BEFORE writeStatusFile, so there is no success marker
        // and no relaunch to recover with.
        let outcome = Self.runBounded("/usr/bin/xattr",
                                      ["-dr", "com.apple.quarantine", url.path],
                                      timeout: Self.quarantineTimeout)
        // Ignore exit status — xattr -d is "success" even when the attr
        // wasn't set on macOS. Non-zero may be benign.
        if case .timedOut = outcome {
            // Not fatal: quarantine left on means Gatekeeper may prompt on
            // first launch, which is a worse first run, not a broken one.
            appendLog("xattr timed out after \(Int(Self.quarantineTimeout))s (non-fatal)")
        }
    }

    static let installedAppPath = "\(NSHomeDirectory())/Applications/StackNudge.app"

    // Move the existing bundle aside, move the new bundle into place. On
    // any error the swap reverts so the user isn't left with a half-
    // installed app. The .old bundle stays on disk until the new bundle's
    // applicationDidFinishLaunching runs Bootstrap.cleanupPostUpdateBackup
    // — that's intentional: it's a rollback safety net for the failure
    // window between swap and successful launch.
    @discardableResult
    private func atomicSwap(extractedAppURL: URL) throws -> URL {
        let fm = FileManager.default
        let target = URL(fileURLWithPath: Self.installedAppPath)
        let backup = URL(fileURLWithPath: Self.installedAppPath + ".old")

        if fm.fileExists(atPath: backup.path) {
            try? fm.removeItem(at: backup)
        }
        let hadOriginal = fm.fileExists(atPath: target.path)
        if hadOriginal {
            try fm.moveItem(at: target, to: backup)
        }
        do {
            try fm.moveItem(at: extractedAppURL, to: target)
        } catch {
            // Best-effort restore.
            if hadOriginal {
                try? fm.moveItem(at: backup, to: target)
            }
            throw UpdateError.swapFailed(underlying: error)
        }

        // Deliberately does NOT remove a pre-1.7 `stack-nudge.app` here.
        // It used to, on the strength of a comment saying the plist "already
        // points at the new path" — true only once migrateBundleNameIfNeeded
        // has run, and that is gated on running from `StackNudge.app`. For a
        // user the v1.6 updater left running modern code from the old-named
        // folder, this deleted the program their loaded launch agent pointed
        // at, and the very next kickstart hung forever (#205). The cleanup
        // still happens: the new bundle's first launch passes that gate and
        // recycles the folder to the Trash, after the switch, not before.
        return target
    }

    // MARK: - Launchd

    // How long a best-effort launchctl call may hold up the restart.
    //
    // Two seconds, because the wait buys nothing. launchd owns the respawn,
    // not launchctl: SIGTERM a `kickstart -k` 10ms in and the job is still
    // killed and still comes back — measured, the job sat in "spawn
    // scheduled" and respawned on its own at t≈10s with a fresh pid.
    // So abandoning the wait abandons only the reporting, never the restart.
    //
    // Ten was the first number here, and it was the worst of both: a
    // crash-looping job's respawn throttle straddles it (measured 10.2s,
    // 11.6s, 20.0s, 20.0s across consecutive runs), so a 10s timeout would
    // fire routinely on jobs that were recovering normally — turning this
    // PR's one new diagnostic into a false alarm — while still being long
    // enough for a user to sit through twice.
    static let kickstartTimeout: TimeInterval = 2

    // How long to wait for the voice daemon's old job to finish tearing down
    // before reloading it. Only spent on an update that re-pointed the
    // daemon, and only as long as the old daemon takes to exit.
    static let daemonTeardownBudget: TimeInterval = 8

    // Extraction and the quarantine walk are over a ~200MB bundle on an
    // arbitrary disk, so these are generous: they exist to catch a wedged
    // child, not to police a slow one.
    static let extractTimeout: TimeInterval = 300
    static let quarantineTimeout: TimeInterval = 120

    // Grace given to SIGTERM before SIGKILL, and again to SIGKILL before we
    // give up waiting for the reap. Both are paid only by a child that
    // ignores SIGTERM — a wedged `launchctl` dies on it immediately
    // (measured), so in practice a bounded call costs its timeout.
    static let terminateGrace: TimeInterval = 2

    // The true worst case for ONE bounded call: the timeout, plus both
    // grace periods. Named because the obvious arithmetic (just the
    // timeout) understates it, and a budget assertion that uses the
    // obvious number is measuring something that isn't the budget.
    static var boundedCallCeiling: TimeInterval { kickstartTimeout + terminateGrace * 2 }

    // Outcome of a bounded subprocess run. `.timedOut` is the case that
    // matters here: it is precisely the one the old unbounded
    // `waitUntilExit()` could not report, because it never returned to
    // report anything.
    enum LaunchctlOutcome: Equatable {
        case exited(Int32)
        case killedBySignal(Int32)
        case timedOut
        case failedToStart(String)
    }

    // Run a subprocess and give up on it after `timeout`.
    //
    // `launchctl kickstart -k` blocks for as long as launchd takes to respawn
    // the job, and when the job's program is missing that is forever.
    // Measured against throwaway agents, and replicated on a second machine:
    //
    //     healthy, long-running      rc 0    0.05s
    //     label not loaded           rc 113  0.03s
    //     ProgramArguments[0] gone   —       never returns ("spawn scheduled")
    //
    // Issue #205 is what that costs: the panel sat on "Restarting
    // stack-nudge…" forever, because the updater thread never reached the
    // lines that relaunch and quit it.
    //
    // Why we can reach that state at all: the voice daemon's plist points at
    // a path *inside the app bundle* (Bootstrap.swift), atomicSwap replaces
    // that bundle wholesale, and the plist is written at install time and
    // never revalidated against the new one.
    //
    // What does NOT cause it, so nobody re-derives it from this comment: a
    // release that ships without the venv. release.yml sets
    // STACKNUDGE_BUNDLE_VENV=1 at job level over both matrix arches, build.sh
    // runs under `set -e`, and ProgramArguments[0] is the venv's python3 —
    // the one file present in any bundle that has a venv at all. Which path
    // was actually missing on the reporting machine is not established and
    // cannot be from the evidence: a hang logged nothing. Hence the timeout
    // below logs the case that used to be silent.
    //
    // Output goes to /dev/null rather than a Pipe nobody drains, so a chatty
    // child cannot fill a pipe buffer and deadlock instead.
    //
    // Static and internal so the timeout path is testable without launchd.
    static func runBounded(_ executable: String,
                           _ args: [String],
                           timeout: TimeInterval,
                           standardError: Any? = nil) -> LaunchctlOutcome {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = args
        task.standardOutput = FileHandle.nullDevice
        // A caller that needs the text passes a FileHandle on a real file.
        // Never a Pipe: an undrained one is the deadlock this helper exists
        // to avoid, and draining it correctly means reading before the wait.
        task.standardError = standardError ?? FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in finished.signal() }
        do {
            try task.run()
        } catch {
            return .failedToStart(error.localizedDescription)
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            // SIGTERM first; SIGKILL if it is wedged badly enough to ignore
            // it, so we never leave the child behind holding the work the
            // timeout was supposed to abandon.
            task.terminate()
            if finished.wait(timeout: .now() + Self.terminateGrace) != .success {
                // Guarded, because this is a raw syscall against a number.
                // Foundation reaps the child before it invokes the
                // termination handler, so between the reap and our wait
                // expiring the pid is free and the kernel may already have
                // handed it to someone else — an unguarded kill would land
                // on an unrelated process of the user's.
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
                // Wait again so we return with the child reaped rather than
                // a zombie: on the restart path we quit moments later, and
                // orphaning a launchctl mid-kickstart is how this file got
                // its reputation.
                _ = finished.wait(timeout: .now() + Self.terminateGrace)
            }
            return .timedOut
        }
        // Foundation puts the SIGNAL number in terminationStatus when the
        // child was killed, so reporting it as an exit code turns a launchctl
        // killed by SIGSEGV into "exited 11" in the one log the user reads.
        if task.terminationReason == .uncaughtSignal {
            return .killedBySignal(task.terminationStatus)
        }
        return .exited(task.terminationStatus)
    }

    // Best-effort, and bounded. Never throws: every caller is on the restart
    // path, where the only thing worse than a failed kickstart is one that
    // prevents the relaunch from happening at all.
    @discardableResult
    private func kickstartLaunchd(_ label: String = Bootstrap.appLabel) -> LaunchctlOutcome {
        let outcome = Self.runBounded(
            "/bin/launchctl",
            ["kickstart", "-k", "gui/\(getuid())/\(label)"],
            timeout: Self.kickstartTimeout)
        switch outcome {
        case .exited(0):
            break
        case .exited(let status):
            // Expected when the agent isn't loaded (fresh dev install, or a
            // shell install that never registered it) — launchctl exits 113.
            // The new bundle is on disk either way.
            appendLog("launchctl kickstart \(label) exited \(status) (non-fatal)")
        case .killedBySignal(let signal):
            appendLog("launchctl kickstart \(label) killed by signal \(signal) (non-fatal)")
        case .timedOut:
            // Not a warning: launchd continues the respawn without us.
            appendLog("launchctl kickstart \(label) still working after "
                      + "\(Int(Self.kickstartTimeout))s; left to launchd")
        case .failedToStart(let message):
            appendLog("launchctl kickstart \(label) could not start: \(message) (non-fatal)")
        }
        return outcome
    }

    // MARK: - Status file

    private func writeStatusFile(state: String, version: String, error: String?) throws {
        var dict: [String: String] = ["state": state, "version": version]
        if let error { dict["error"] = error }
        let data = try JSONSerialization.data(withJSONObject: dict)
        try data.write(to: URL(fileURLWithPath: Self.statusPath))
    }

    // MARK: - State helpers

    private func setPhase(_ phase: UpdatePhase) {
        DispatchQueue.main.async { [weak self] in
            guard let nav = self?.nav else { return }
            if phase.step >= nav.updaterPhase.step {
                nav.updaterPhase = phase
            }
        }
    }

    private func appendLog(_ line: String) {
        DispatchQueue.main.async { [weak self] in
            guard let nav = self?.nav else { return }
            let prefix = nav.updaterLog.isEmpty ? "" : "\n"
            nav.updaterLog += prefix + line
        }
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription
                   ?? error.localizedDescription
        DispatchQueue.main.async { [weak self] in
            self?.nav?.updaterPhase = .failed
            let prefix = self?.nav?.updaterLog.isEmpty == false ? "\n" : ""
            self?.nav?.updaterLog = (self?.nav?.updaterLog ?? "") + prefix
                + "ERROR: " + message
        }
        // Persist for the next-launch toast so a relaunched panel can
        // surface the failure (mostly defensive — we don't expect launchd
        // to restart us mid-update, but if it does, we want context).
        try? writeStatusFile(state: "failed", version: "", error: message)
    }

    // `retiring` names a launch agent to boot out first — see
    // restartSequence for when and why. It runs inside the delay, not before
    // it, so the relaunch request has two seconds to land before a bootout
    // that may kill this process.
    private func scheduleAutoQuit(retiring label: String?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if let label {
                _ = Self.runBounded("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"],
                                    timeout: Self.kickstartTimeout)
            }
            NSApp.terminate(nil)
        }
    }

    private func currentArch() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let raw = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
        // Normalize: uname returns "arm64" or "x86_64" on macOS already.
        return raw
    }

    private func byteCount(_ bytes: Int) -> String {
        let mb = Double(bytes) / 1_048_576
        return String(format: "%.1f MB", mb)
    }

    // MARK: - Post-launch status pickup
}

// Pipeline errors surfaced into nav.updaterLog via fail(). Each case
// carries enough context to debug a CI artifact gone wrong without
// dropping into stderr.
enum UpdateError: LocalizedError {
    case releaseFetchFailed
    case malformedReleaseJSON(String)
    case noArtifactForArch(arch: String)
    case downloadHTTP(status: Int)
    case downloadSizeMismatch(expected: Int, got: Int)
    case checksumFetchFailed
    case checksumSidecarMissing(assetName: String)
    case checksumMismatch(expected: String, actual: String, assetName: String)
    case extractFailed(stderr: String)
    case swapFailed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .releaseFetchFailed:
            return "Couldn't reach GitHub Releases (and gh CLI fallback also failed)."
        case .malformedReleaseJSON(let detail):
            return "Release JSON didn't match expected shape: \(detail)"
        case .noArtifactForArch(let arch):
            return "No release artifact found for arch '\(arch)'. Expected something like stack-nudge-vX.Y.Z-macos-\(arch).tar.gz."
        case .downloadHTTP(let status):
            return "Download failed with HTTP status \(status)."
        case .downloadSizeMismatch(let expected, let got):
            return "Downloaded \(got) bytes, expected \(expected) bytes."
        case .checksumFetchFailed:
            return "Couldn't fetch the .sha256 sidecar for the release artifact."
        case .checksumSidecarMissing(let assetName):
            return "No .sha256 sidecar published for \(assetName) — refusing to install an unverified update."
        case .checksumMismatch(let expected, let actual, let assetName):
            return "Checksum mismatch for \(assetName). Expected \(expected), got \(actual)."
        case .extractFailed(let stderr):
            return "tar failed during extract: \(stderr)"
        case .swapFailed(let underlying):
            return "Failed to swap installed bundle: \(underlying.localizedDescription)"
        }
    }
}

// Wrapper extension so we can keep the existing class members + the
// post-launch status pickup in the original file structure.
extension Updater {

    // Called from PanelController.applicationDidFinishLaunching to read any
    // status file the runner left behind during the previous panel's death
    // and surface a result toast. The file is consumed on read.
    static func consumePostUpdateStatus() -> (state: String, version: String, error: String?)? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: statusPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: String]
        else { return nil }
        try? FileManager.default.removeItem(atPath: statusPath)
        let state = json["state"] ?? ""
        let version = json["version"] ?? ""
        let error = json["error"]
        return (state, version, error)
    }
}

// MARK: - Confirmation view

// Shown when the user clicks the "Update available" row before the install
// actually starts. Surfaces the release notes (or a graceful fallback when
// the API is unreachable) so the user knows what they're about to install.
struct UpdateConfirmView: View {

    @ObservedObject var nav: PanelNav
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    Divider().opacity(0.4)
                    notes
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .background(ThinScrollers())
            }

            PageFooter {
                FooterHint(label: "Update now", keys: ["⏎"], primary: true)
                FooterDivider()
                FooterHint(label: "Cancel", keys: ["←"])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Update stack-nudge")
                    .font(.headline)
                if let version = nav.updateAvailable {
                    Text("v\(version)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var notes: some View {
        Text("Release notes")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
        if let body = nav.updateReleaseNotes, !body.isEmpty {
            MarkdownNotesView(source: body)
        } else {
            Text("Release notes unavailable. The update will clone the latest source from GitHub and reinstall in place.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Post-update view

// Welcome-style screen shown automatically on the first launch after a
// successful update. Mirrors WelcomeView's layout (scrollable body + action
// bar) so the visual language stays consistent. Enter presses the focused
// button (Got it until Tab moves to Turn on); Got it sets nav.mode = .events.
struct PostUpdateView: View {

    @ObservedObject var nav: PanelNav
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if nav.showCompanionOffer { companionOffer }
                    if let notes = nav.postUpdateNotes, !notes.isEmpty {
                        Text("What's new")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                            .padding(.top, 4)
                        MarkdownNotesView(source: notes)
                    } else {
                        Text("Release notes unavailable. You can browse the full changelog on GitHub.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 18)
                .background(ThinScrollers())
            }
            actionBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Shown once: leaving the screen counts as having seen it, whichever way
    // the user leaves.
    private var companionOffer: some View {
        HStack(alignment: .center, spacing: 12) {
            CharacterLayerHost(skin: CompanionSkins.skin(id: CompanionOutfit.skinID(for: CompanionSkins.defaultID,
                                                                              outfit: nav.companionOutfit, on: Date())),
                               mode: .idle,
                               still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                               size: CGSize(width: 54, height: 60), active: true)
                .frame(width: 54, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text("Meet Stacky").font(.subheadline.weight(.semibold))
                Text("Stacky floats on your desktop in place of the pill and reacts to your agents. Click Stacky for the panel, drag it anywhere. Change it any time in Settings → Companion.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Turn on") { nav.acceptCompanionOffer() }
                .padding(2)
                .overlay(focusRing(nav.postUpdateFocus == .turnOn, radius: 7))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .onDisappear { nav.markCompanionOffered() }
    }

    // The ring Settings rows use for the selection.
    private func focusRing(_ focused: Bool, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(focused ? 0.6 : 0), lineWidth: 1.5)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title3)
                .foregroundStyle(Color.green)
            VStack(alignment: .leading, spacing: 1) {
                Text("Updated to v\(nav.postUpdateVersion ?? "?")")
                    .font(.title3.weight(.semibold))
                Text("stack-nudge has been upgraded in the background.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            if nav.showCompanionOffer {
                FooterHint(label: "Move", keys: ["Tab"])
            }
            Spacer()
            Button {
                onDismiss()
            } label: {
                HStack(spacing: 6) {
                    Text("Got it").font(.subheadline.weight(.medium))
                    KeyCapView(symbol: "⏎")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.25))
            )
            .overlay(focusRing(!nav.showCompanionOffer || nav.postUpdateFocus == .gotIt, radius: 6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            ZStack {
                Color.primary.opacity(0.05)
                Rectangle()
                    .fill(Color.primary.opacity(0.1))
                    .frame(height: 0.5)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        )
    }
}

// MARK: - Markdown notes renderer

// Tiny line-by-line markdown renderer for release notes. Handles the four
// shapes release-please emits: ## / ### headings, bullet rows (* or -),
// blank lines as paragraph breaks, and paragraphs. Inline formatting
// (links, bold, italic, code) is passed through to SwiftUI's built-in
// AttributedString markdown parser via Text(.init(string)).
//
// We deliberately keep this minimal — no nested lists, no tables, no code
// blocks. release-please's auto-generated CHANGELOGs don't use them, and
// the panel is too narrow to render them well anyway.
struct MarkdownNotesView: View {

    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                render(line)
            }
        }
        .textSelection(.enabled)
    }

    private enum Line {
        case heading(level: Int, text: String)
        case bullet(text: String)
        case paragraph(text: String)
        case blank
    }

    private var lines: [Line] {
        source.split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return .blank }
            if trimmed.hasPrefix("### ") {
                return .heading(level: 3, text: String(trimmed.dropFirst(4)))
            }
            if trimmed.hasPrefix("## ") {
                return .heading(level: 2, text: String(trimmed.dropFirst(3)))
            }
            if trimmed.hasPrefix("# ") {
                return .heading(level: 1, text: String(trimmed.dropFirst(2)))
            }
            if trimmed.hasPrefix("* ") || trimmed.hasPrefix("- ") {
                return .bullet(text: String(trimmed.dropFirst(2)))
            }
            return .paragraph(text: trimmed)
        }
    }

    @ViewBuilder
    private func render(_ line: Line) -> some View {
        switch line {
        case .blank:
            Color.clear.frame(height: 2)
        case .heading(let level, let text):
            Text(attributed(text))
                .font(headingFont(for: level))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level == 2 ? 4 : 0)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(attributed(text))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
        case .paragraph(let text):
            Text(attributed(text))
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Heading sizes scaled for the 420px-wide panel — h2 is "subheadline
    // bold", h3 is "footnote bold". Anything bigger looks shouty.
    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .headline
        case 2: return .subheadline.weight(.semibold)
        default: return .footnote.weight(.semibold)
        }
    }

    // Parse a single line's inline markdown (links, bold, italic, code)
    // into an AttributedString. Falls back to a plain string on error.
    private func attributed(_ source: String) -> AttributedString {
        if let attr = try? AttributedString(markdown: source) {
            return attr
        }
        return AttributedString(source)
    }
}

// MARK: - Updating view

// Shown while install.sh is running. Top half: spinner + current phase
// label + step counter. Bottom half: the raw install output, always shown
// so a slow or stuck step can be read without asking for it.
struct UpdatingView: View {

    @ObservedObject var nav: PanelNav

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                phaseHeader
                progressBar
                output
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            PageFooter {
                if nav.updaterPhase == .failed {
                    FooterHint(label: "Back", keys: ["←"])
                } else {
                    FooterHint(label: "Don't quit stack-nudge during update", keys: [])
                }
            }
        }
    }

    private var phaseHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            if nav.updaterPhase == .failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
            } else if nav.updaterPhase == .done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(nav.updaterPhase.label)
                .font(.headline)
            Spacer()
        }
    }

    private var progressBar: some View {
        let fraction = Double(nav.updaterPhase.step) / Double(UpdatePhase.totalSteps)
        return ProgressView(value: fraction)
            .tint(nav.updaterPhase == .failed ? .red : .accentColor)
    }

    private static let outputEnd = "output-end"

    private var output: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Output")
                .font(.caption)
                .foregroundStyle(.secondary)
            // Takes whatever height the page has left, never more, so the panel
            // keeps its size. Once the output outgrows it, it follows the newest
            // line, so the step that's running is the one on screen.
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(nav.updaterLog.isEmpty ? "Waiting for output…" : nav.updaterLog)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                        Color.clear.frame(height: 0).id(Self.outputEnd)
                    }
                }
                .background(ThinScrollers())
                .onChange(of: nav.updaterLog) { _ in
                    proxy.scrollTo(Self.outputEnd, anchor: .bottom)
                }
                .onAppear { proxy.scrollTo(Self.outputEnd, anchor: .bottom) }
            }
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }
}

