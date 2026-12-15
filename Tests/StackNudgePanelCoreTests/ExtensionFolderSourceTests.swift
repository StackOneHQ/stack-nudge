import XCTest

@testable import StackNudgePanelCore

// A catalogue in a folder on this Mac: how the setting names one, what it may
// grant, and reading its index and packages from disk the way a release's
// are read from GitHub.
final class ExtensionFolderSourceTests: XCTestCase {

    private var folder = ""
    private let fileManager = FileManager.default

    override func setUp() {
        super.setUp()
        folder = NSTemporaryDirectory() + "stack-nudge-folder-source-\(UUID().uuidString)"
        try? fileManager.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fileManager.removeItem(atPath: folder)
        super.tearDown()
    }

    private func write(_ name: String, _ data: Data) {
        fileManager.createFile(atPath: "\(folder)/\(name)", contents: data)
    }

    private func entry(_ id: String, tier: String? = nil) -> ExtensionInstaller.IndexEntry {
        ExtensionInstaller.IndexEntry(id: id, name: id, version: "1.0.0", description: "",
                                      asset: "extension-\(id)-1.0.0.tar.gz", sha256: "ab",
                                      requires: [], config: [], tier: tier)
    }

    // The index as scripts/package-extensions.sh writes it.
    private func indexJSON(_ entries: [ExtensionInstaller.IndexEntry]) -> Data {
        struct Document: Encodable {
            let schema: Int
            let extensions: [ExtensionInstaller.IndexEntry]
        }
        // swiftlint:disable:next force_try
        return try! JSONEncoder().encode(Document(schema: ExtensionInstaller.indexSchema, extensions: entries))
    }

    // MARK: - Naming a folder

    func testAPathStartingWithASlashIsAFolder() {
        let actual = ExtensionSource(slug: " /Users/someone/catalogue/dist/extensions ")
        XCTAssertEqual(actual?.folder, "/Users/someone/catalogue/dist/extensions")
        XCTAssertNil(actual?.owner)
        XCTAssertEqual(actual?.slug, "/Users/someone/catalogue/dist/extensions")
    }

    func testATildeIsTheHomeDirectory() {
        XCTAssertEqual(ExtensionSource.folderPath("~/catalogue/dist", home: "/Users/someone"),
                       "/Users/someone/catalogue/dist")
        XCTAssertEqual(ExtensionSource.folderPath("~", home: "/Users/someone"), "/Users/someone")
        XCTAssertEqual(ExtensionSource(slug: "~/x")?.folder,
                       fileManager.homeDirectoryForCurrentUser.appendingPathComponent("x").path)
    }

    // Two ways of writing the same folder are one source, so neither a repeat
    // nor a record written the other way reads as a different catalogue.
    func testAFolderIsStandardised() {
        XCTAssertEqual(ExtensionSource(slug: "/a/b/../c/./dist/")?.folder, "/a/c/dist")
        XCTAssertTrue(ExtensionSource.same("/a/c/dist", "/a/b/../c/dist/"))
        let actual = ExtensionSource.configured([ExtensionSource.configKey: "/a/c/dist, /a/c/dist/"])
        XCTAssertEqual(actual.sources.map(\.slug), ["/a/c/dist"])
    }

    // Only the user's own home is expanded, and the setting is one line.
    func testAnythingElseIsNotAFolder() {
        for bad in ["~someone/x", "relative/path/x", "/a/b\nKEY=x", "/a\u{0}b", "/Users/me/Notes, 2026/dist"] {
            XCTAssertNil(ExtensionSource(slug: bad)?.folder, bad.debugDescription)
        }
    }

    func testAFolderIsNeverTheSameSourceAsARepository() {
        let folder = ExtensionSource(folder: "/StackOneHQ/stack-nudge-extensions-marketplace")
        XCTAssertFalse(folder.isBuiltIn)
        XCTAssertFalse(folder.sameSource(as: ExtensionSource(owner: "StackOneHQ",
                                                             repo: "stack-nudge-extensions-marketplace")))
    }

    func testTheSettingMixesRepositoriesAndFolders() {
        let actual = ExtensionSource.configured(
            [ExtensionSource.configKey: "StackOneHQ/stack-nudge-internal-marketplace, /tmp/dist, nonsense"])
        XCTAssertEqual(actual.sources.map(\.slug), ["StackOneHQ/stack-nudge-internal-marketplace", "/tmp/dist"])
        XCTAssertEqual(actual.ignored, ["nonsense"])
    }

    func testAddingAFolderWritesItsAbsolutePathAndRefusesItTwice() {
        let home = fileManager.homeDirectoryForCurrentUser.path
        XCTAssertEqual(ExtensionSource.adding("~/dist/", to: "a/b"), .success("a/b,\(home)/dist"))
        XCTAssertEqual(ExtensionSource.adding("~/dist", to: "\(home)/dist"), .failure(.alreadyAdded))
    }

    // Saved, a comma would split one folder into two entries.
    func testAFolderWithACommaIsNotAdded() {
        XCTAssertEqual(ExtensionSource.adding("/Users/me/Notes, 2026/dist", to: nil), .failure(.notOwnerRepo))
    }

    // GitHub names compare without case, paths on a case-sensitive volume don't.
    func testAFoldersSyncKeyKeepsItsCase() {
        XCTAssertEqual(ExtensionCatalog.syncKey("/Users/me/Dist"), "/Users/me/Dist")
        XCTAssertEqual(ExtensionCatalog.syncKey("StackOneHQ/Repo"), "stackonehq/repo")
    }

    func testAFolderIsLabelledFromHome() {
        let home = fileManager.homeDirectoryForCurrentUser.path
        XCTAssertEqual(ExtensionSource.label("\(home)/catalogue/dist"), "~/catalogue/dist")
        XCTAssertEqual(ExtensionSource.label("StackOneHQ/x"), "StackOneHQ/x")
    }

    // MARK: - What a folder may grant

    // Anything running as the user can write a folder, so nothing vouches for
    // what its index says, whatever the folder is called.
    func testAFolderIsHeldToView() {
        let source = ExtensionSource(folder: "/Users/someone/stack-nudge-internal-marketplace/dist/extensions")
        XCTAssertEqual(source.ceiling, .view)
        let actual = ExtensionInstaller.merging(
            builtIn: [], extra: [(source: source, result: .success([entry("exchange", tier: "trusted")]))])
        XCTAssertEqual(actual.entries.first?.reviewedTier, .view)
        XCTAssertEqual(actual.entries.first?.source, source.slug)
    }

    // A token is only read, and the keychain only asked, for a repository.
    func testOnlyARepositoryReadsGitHub() {
        XCTAssertFalse(ExtensionInstaller.readsGitHub([ExtensionSource(folder: "/tmp/dist")]))
        XCTAssertFalse(ExtensionInstaller.readsGitHub([]))
        XCTAssertTrue(ExtensionInstaller.readsGitHub([ExtensionSource(folder: "/tmp/dist"),
                                                      ExtensionSource(owner: "a", repo: "b")]))
    }

    // MARK: - Reading the folder

    func testTheIndexIsReadFromTheFolder() {
        write("extensions-index.json", indexJSON([entry("derby")]))
        XCTAssertEqual(try ExtensionInstaller.folderCatalogue(folder).get().map(\.id), ["derby"])
    }

    // Most likely the checkout rather than what was packaged from it.
    func testAFolderWithNoIndexSaysSo() {
        write("README.md", Data("hi".utf8))
        XCTAssertEqual(ExtensionInstaller.folderCatalogue(folder), .failure(.folderHasNoIndex(folder)))
    }

    func testAFolderThatIsNotThereSaysSo() {
        let missing = folder + "/nope"
        XCTAssertEqual(ExtensionInstaller.folderCatalogue(missing), .failure(.folderUnreadable(missing)))
    }

    // A symlink could name a file anywhere, so it isn't one of the folder's files.
    func testASymlinkInTheFolderIsNotAnAsset() throws {
        let outside = NSTemporaryDirectory() + "stack-nudge-outside-\(UUID().uuidString).json"
        fileManager.createFile(atPath: outside, contents: indexJSON([entry("derby")]))
        defer { try? fileManager.removeItem(atPath: outside) }
        try fileManager.createSymbolicLink(atPath: "\(folder)/extensions-index.json",
                                           withDestinationPath: outside)
        write("extension-derby-1.0.0.tar.gz", Data("x".utf8))

        let actual = ExtensionInstaller.folderAssets(folder)

        XCTAssertEqual(actual.map { Set($0.keys) }, ["extension-derby-1.0.0.tar.gz"])
        XCTAssertEqual(ExtensionInstaller.folderCatalogue(folder), .failure(.folderHasNoIndex(folder)))
    }

    func testAFileSwappedForASymlinkAfterListingIsNotRead() throws {
        write("extensions-index.json", Data("[]".utf8))
        let url = try XCTUnwrap(ExtensionInstaller.folderAssets(folder)?["extensions-index.json"])
        try fileManager.removeItem(at: url)
        try fileManager.createSymbolicLink(atPath: url.path, withDestinationPath: "/etc/hosts")
        XCTAssertNil(ExtensionInstaller.folderGET(url))
    }

    // MARK: - Installing from it

    // Everything the install checks for a download it checks here: the
    // sidecar in the folder is what the package is held to.
    func testAnInstallFromTheFolderIsCheckedAgainstItsSidecar() {
        let payload = Data("a plausible tarball".utf8)
        let hash = ExtensionInstaller.sha256Hex(payload)
        write("extension-derby-1.0.0.tar.gz", payload)
        write("extension-derby-1.0.0.tar.gz.sha256", Data("\(hash)  extension-derby-1.0.0.tar.gz\n".utf8))
        let target = ExtensionInstaller.IndexEntry(id: "derby", name: "Derby", version: "1.0.0", description: "",
                                                   asset: "extension-derby-1.0.0.tar.gz", sha256: hash,
                                                   requires: [], config: [])
        let root = folder + "/installed"
        let manifest = Data(#"{"id":"derby","name":"Derby","version":"1.0.0","schema":1}"#.utf8)

        let actual = ExtensionInstaller.install(
            target, from: ExtensionInstaller.folderSources(folder), into: root,
            listArchive: { _ in ("derby/\nderby/manifest.json\n",
                                 "drwxr-xr-x  0 a b 0 Jan 1 00:00 derby/\n"
                                 + "-rw-r--r--  0 a b 9 Jan 1 00:00 derby/manifest.json\n") },
            extract: { _, directory in
                let dir = URL(fileURLWithPath: directory).appendingPathComponent("derby")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                return (try? manifest.write(to: dir.appendingPathComponent("manifest.json"))) != nil
            })

        XCTAssertEqual(actual, .success("derby"))
        XCTAssertTrue(fileManager.fileExists(atPath: "\(root)/derby/manifest.json"))
    }

    // The index and the package agree, and the sidecar beside them doesn't:
    // the sidecar is the one that counts.
    func testAPackageThatDoesNotMatchTheFoldersSidecarIsNotInstalled() {
        let payload = Data("a plausible tarball".utf8)
        let hash = ExtensionInstaller.sha256Hex(payload)
        let other = ExtensionInstaller.sha256Hex(Data("something else".utf8))
        write("extension-derby-1.0.0.tar.gz", payload)
        write("extension-derby-1.0.0.tar.gz.sha256", Data("\(other)  extension-derby-1.0.0.tar.gz\n".utf8))
        let target = ExtensionInstaller.IndexEntry(id: "derby", name: "Derby", version: "1.0.0", description: "",
                                                   asset: "extension-derby-1.0.0.tar.gz", sha256: hash,
                                                   requires: [], config: [])

        let actual = ExtensionInstaller.install(target, from: ExtensionInstaller.folderSources(folder),
                                                into: folder + "/installed",
                                                listArchive: { _ in XCTFail("listed before verifying"); return nil },
                                                extract: { _, _ in XCTFail("extracted before verifying"); return false })

        XCTAssertEqual(actual, .failure(.checksumMismatch(expected: other, actual: hash)))
        XCTAssertFalse(fileManager.fileExists(atPath: folder + "/installed/derby"))
    }

    func testAPackageTheFolderDoesNotHoldIsNotInstalled() {
        let actual = ExtensionInstaller.install(entry("derby"), from: ExtensionInstaller.folderSources(folder),
                                                into: folder + "/installed")
        XCTAssertEqual(actual, .failure(.downloadFailed("extension-derby-1.0.0.tar.gz")))
    }
}
