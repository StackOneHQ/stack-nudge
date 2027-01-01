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
        SpeechBacklog.Line(text: text, voice: "af_aoede", speed: "1.0", language: nil, normalize: false,
                           queuedAt: start.addingTimeInterval(offset))
    }

    func test_linesComeOutInTheOrderTheyArrived() {
        var subject = SpeechBacklog()
        subject.add(line("one"))
        subject.add(line("two"))
        let first = subject.next(now: start)
        XCTAssertEqual(first?.text, "one")
        subject.remove(first!)
        let second = subject.next(now: start)
        XCTAssertEqual(second?.text, "two")
        subject.remove(second!)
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
        XCTAssertTrue(subject.lines.isEmpty)
    }

    func test_removeTakesThatLineWhereverItIs() {
        var subject = SpeechBacklog()
        subject.add(line("one"))
        subject.add(line("two"))
        subject.remove(line("two"))
        subject.remove(line("gone"))
        XCTAssertEqual(subject.lines.map(\.text), ["one"])
    }
}

// The backlog as Speaker drives it: one client at a time, and what each exit
// does to the line it ran for.
final class SpeechSchedulerTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_000)

    private func line(_ text: String, at offset: TimeInterval = 0) -> SpeechBacklog.Line {
        SpeechBacklog.Line(text: text, voice: "af_aoede", speed: "1.0", language: nil, normalize: false,
                           queuedAt: start.addingTimeInterval(offset))
    }

    private func at(_ offset: TimeInterval) -> Date { start.addingTimeInterval(offset) }

    func test_oneClientAtATime() {
        var subject = SpeechScheduler()
        subject.add(line("one"))
        subject.add(line("two"))
        XCTAssertEqual(subject.nextOffer(now: start)?.text, "one")
        XCTAssertNil(subject.nextOffer(now: start))
        XCTAssertEqual(subject.settle(.accepted, now: start), .next(cancelDaemon: false))
        XCTAssertEqual(subject.nextOffer(now: start)?.text, "two")
    }

    func test_aRefusedLineIsOfferedAgain() {
        var subject = SpeechScheduler()
        subject.add(line("one"))
        _ = subject.nextOffer(now: start)
        XCTAssertEqual(subject.settle(.busy, now: start), .retry(cancelDaemon: false))
        XCTAssertEqual(subject.nextOffer(now: at(1.5))?.text, "one")
    }

    func test_aLineRefusedForTheWholeWindowCancelsTheDaemon() {
        var subject = SpeechScheduler()
        subject.add(line("one"))
        _ = subject.nextOffer(now: start)
        XCTAssertEqual(subject.settle(.busy, now: start), .retry(cancelDaemon: false))
        _ = subject.nextOffer(now: at(Speaker.wedgedAfter))
        XCTAssertEqual(subject.settle(.busy, now: at(Speaker.wedgedAfter)), .retry(cancelDaemon: true))
    }

    func test_aRefusalThatEndedByExpiryDoesNotAgeTheNextBurst() {
        // Refused from t=40, expired at t=45 unspoken. A new burst's first
        // refusal at t=200 is an ordinary full queue, not 160 s of refusals.
        var subject = SpeechScheduler()
        subject.add(line("old"))
        _ = subject.nextOffer(now: at(40))
        _ = subject.settle(.busy, now: at(40))
        XCTAssertNil(subject.nextOffer(now: at(SpeechBacklog.maxAge)))
        subject.add(line("new", at: 200))
        _ = subject.nextOffer(now: at(200))
        XCTAssertEqual(subject.settle(.busy, now: at(200)), .retry(cancelDaemon: false))
    }

    func test_aRefusalBeforeACancelDoesNotAgeTheNextLine() {
        var subject = SpeechScheduler()
        subject.add(line("old"))
        _ = subject.nextOffer(now: start)
        _ = subject.settle(.busy, now: start)
        subject.cancel()
        subject.add(line("new", at: 100))
        _ = subject.nextOffer(now: at(100))
        XCTAssertEqual(subject.settle(.busy, now: at(100)), .retry(cancelDaemon: false))
    }

    func test_aLineAskedForAfterACancelSurvivesTheInterruptedClient() {
        // Speak-selection during a nudge's flight: cancel, then the selection.
        // The nudge's exit must not take the selection with it.
        var subject = SpeechScheduler()
        subject.add(line("nudge"))
        _ = subject.nextOffer(now: start)
        subject.cancel()
        subject.add(line("selection"))
        XCTAssertEqual(subject.settle(.failed, now: start), .next(cancelDaemon: false))
        XCTAssertEqual(subject.nextOffer(now: start)?.text, "selection")
    }

    func test_aLineTheDaemonTookAfterTheCancelIsCancelledToo() {
        // The cancel reached the daemon before the nudge did, so the nudge
        // would play over the selection.
        var subject = SpeechScheduler()
        subject.add(line("nudge"))
        _ = subject.nextOffer(now: start)
        subject.cancel()
        subject.add(line("selection"))
        XCTAssertEqual(subject.settle(.accepted, now: start), .next(cancelDaemon: true))
        XCTAssertEqual(subject.nextOffer(now: start)?.text, "selection")
    }

    func test_aRefusedLineIsNotRetriedAfterACancel() {
        var subject = SpeechScheduler()
        subject.add(line("nudge"))
        _ = subject.nextOffer(now: start)
        subject.cancel()
        XCTAssertEqual(subject.settle(.busy, now: start), .next(cancelDaemon: false))
        XCTAssertNil(subject.nextOffer(now: start))
    }

    func test_anOverflowDuringAFlightLosesOnlyTheOldestWaitingLine() {
        var subject = SpeechScheduler()
        subject.add(line("playing"))
        _ = subject.nextOffer(now: start)
        for index in 1...SpeechBacklog.maxLines + 1 { subject.add(line("waiting \(index)")) }
        _ = subject.settle(.accepted, now: start)
        var spoken: [String] = []
        while let next = subject.nextOffer(now: start) {
            spoken.append(next.text)
            _ = subject.settle(.accepted, now: start)
        }
        XCTAssertEqual(spoken, (2...SpeechBacklog.maxLines + 1).map { "waiting \($0)" })
    }

    func test_aClientThatWouldNotStartDropsItsLine() {
        var subject = SpeechScheduler()
        subject.add(line("one"))
        subject.add(line("two"))
        _ = subject.nextOffer(now: start)
        subject.launchFailed()
        XCTAssertEqual(subject.nextOffer(now: start)?.text, "two")
    }
}
