import XCTest

@testable import StackNudgePanelCore

// How a `stackvox say` exit is read, and when refusals stop meaning "full" and
// start meaning "wedged".
final class SpeakerRecoveryTests: XCTestCase {

    // MARK: - sayOutcome

    func test_sayOutcome_cleanExitIsAccepted() {
        XCTAssertEqual(Speaker.sayOutcome(exitCode: 0, terminatedBySignal: false), .accepted)
    }

    func test_sayOutcome_refusalIsBusy() {
        // Exit 2 is any reply but "ok": "busy" from a full queue, mostly.
        XCTAssertEqual(Speaker.sayOutcome(exitCode: 2, terminatedBySignal: false), .busy)
    }

    func test_sayOutcome_clientErrorFails() {
        // Empty text or a failed --normalize: the same on every retry.
        XCTAssertEqual(Speaker.sayOutcome(exitCode: 1, terminatedBySignal: false), .failed)
    }

    func test_sayOutcome_killedBySignalFailsWhateverTheExitCode() {
        // Quit or Mute killed the client; its line is not offered again.
        XCTAssertEqual(Speaker.sayOutcome(exitCode: 15, terminatedBySignal: true), .failed)
        XCTAssertEqual(Speaker.sayOutcome(exitCode: 0, terminatedBySignal: true), .failed)
    }

    // MARK: - looksWedged

    func test_looksWedged_notWhileTheQueueIsMerelyFull() {
        let since = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(Speaker.looksWedged(busySince: since,
                                           now: since.addingTimeInterval(Speaker.wedgedAfter - 1)))
    }

    func test_looksWedged_onceRefusalsOutlastTheWindow() {
        let since = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(Speaker.looksWedged(busySince: since,
                                          now: since.addingTimeInterval(Speaker.wedgedAfter)))
    }

    func test_aRetryComesWellInsideTheWedgeWindow() {
        // Several retries have to fit before a full queue is mistaken for a
        // wedged one.
        XCTAssertGreaterThan(Speaker.wedgedAfter / Speaker.busyRetryDelay, 10)
    }
}

final class SpeechBacklogTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_000)

    private func line(_ text: String, at offset: TimeInterval = 0) -> SpeechBacklog.Line {
        SpeechBacklog.Line(text: text, voice: "af_aoede", speed: "1.0", normalize: false,
                           queuedAt: start.addingTimeInterval(offset))
    }

    func test_linesComeOutInTheOrderTheyArrived() {
        var subject = SpeechBacklog()
        subject.add(line("one"))
        subject.add(line("two"))
        XCTAssertEqual(subject.next(now: start)?.text, "one")
        subject.removeHead()
        XCTAssertEqual(subject.next(now: start)?.text, "two")
        subject.removeHead()
        XCTAssertNil(subject.next(now: start))
    }

    func test_aRefusedLineStaysAtTheHead() {
        var subject = SpeechBacklog()
        subject.add(line("one"))
        subject.add(line("two"))
        XCTAssertEqual(subject.next(now: start)?.text, "one")
        XCTAssertEqual(subject.next(now: start)?.text, "one")
    }

    func test_aLineAlreadyWaitingIsNotQueuedTwice() {
        var subject = SpeechBacklog()
        subject.add(line("selene awaits your response"))
        subject.add(line("theia is ready"))
        subject.add(line("selene awaits your response", at: 5))
        XCTAssertEqual(subject.lines.map(\.text), ["selene awaits your response", "theia is ready"])
    }

    func test_theOldestGoOnceTheBacklogIsFull() {
        var subject = SpeechBacklog()
        for index in 0..<(SpeechBacklog.maxLines + 2) { subject.add(line("line \(index)")) }
        XCTAssertEqual(subject.lines.count, SpeechBacklog.maxLines)
        XCTAssertEqual(subject.lines.first?.text, "line 2")
        XCTAssertEqual(subject.lines.last?.text, "line \(SpeechBacklog.maxLines + 1)")
    }

    func test_aLineThatWaitedTooLongIsDroppedUnspoken() {
        var subject = SpeechBacklog()
        subject.add(line("stale"))
        subject.add(line("fresh", at: 20))
        let actual = subject.next(now: start.addingTimeInterval(SpeechBacklog.maxAge))
        XCTAssertEqual(actual?.text, "fresh")
        XCTAssertEqual(subject.lines.map(\.text), ["fresh"])
    }

    func test_clearEmptiesIt() {
        var subject = SpeechBacklog()
        subject.add(line("one"))
        subject.clear()
        XCTAssertNil(subject.next(now: start))
        subject.removeHead()
        XCTAssertTrue(subject.lines.isEmpty)
    }
}
