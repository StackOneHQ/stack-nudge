import XCTest

@testable import StackNudgePanelCore

// app.log and daemon.log are rotated by the app itself, since updates never run
// install.sh. The log stays the file launchd writes to, so it is emptied in
// place, with the old contents kept beside it.
final class LogRotationTests: XCTestCase {

    private func scratchLog(bytes: Int) throws -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("log-rotation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("app.log").path
        FileManager.default.createFile(atPath: path, contents: Data(repeating: UInt8(ascii: "x"), count: bytes))
        return path
    }

    private func size(_ path: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int
    }

    func test_aLogOverTheLimitIsKeptAsOldAndEmptied() throws {
        let path = try scratchLog(bytes: 200)
        XCTAssertTrue(LogRotation.rotateIfLarge(path, limit: 100))
        XCTAssertEqual(size(path), 0)
        XCTAssertEqual(size(path + ".old"), 200)
    }

    func test_aLogWithinTheLimitIsLeftAlone() throws {
        let path = try scratchLog(bytes: 100)
        XCTAssertFalse(LogRotation.rotateIfLarge(path, limit: 100))
        XCTAssertEqual(size(path), 100)
        XCTAssertNil(size(path + ".old"))
    }

    func test_aMissingLogIsANoOp() {
        XCTAssertFalse(LogRotation.rotateIfLarge("/nonexistent/stack-nudge/app.log", limit: 0))
    }

    func test_aPreviousOldLogIsReplaced() throws {
        let path = try scratchLog(bytes: 300)
        FileManager.default.createFile(atPath: path + ".old", contents: Data("stale".utf8))
        XCTAssertTrue(LogRotation.rotateIfLarge(path, limit: 100))
        XCTAssertEqual(size(path + ".old"), 300)
    }

    // What launchd's descriptor does after the truncate: an append-mode writer
    // opened before the rotation carries on at the new end, not at its old offset.
    func test_aWriterOpenedForAppendCarriesOnFromTheStart() throws {
        let path = try scratchLog(bytes: 200)
        let fd = open(path, O_WRONLY | O_APPEND)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        XCTAssertTrue(LogRotation.rotateIfLarge(path, limit: 100))
        let line = Array("next line\n".utf8)
        XCTAssertEqual(write(fd, line, line.count), line.count)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "next line\n")
    }
}
