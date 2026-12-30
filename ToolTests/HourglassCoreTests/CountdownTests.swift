import Testing
@testable import HourglassCore

struct CountdownTests {
    private let start = ContinuousClock.now
    private func at(_ seconds: Double) -> ContinuousClock.Instant { start.advanced(by: .seconds(seconds)) }
    private func running(_ seconds: Int = 600) -> Countdown {
        var countdown = Countdown()
        countdown.start(.seconds(seconds), name: "tea", at: start)
        return countdown
    }

    @Test func pausingKeepsWhatIsLeft() {
        var countdown = running()
        countdown.pauseOrResume(at: at(100))
        #expect(countdown.isPaused && countdown.remaining(at: at(5000)) == .seconds(500))
        #expect(countdown.settle(at: at(5000)) == nil)
        countdown.pauseOrResume(at: at(5000))
        #expect(countdown.remaining(at: at(5100)) == .seconds(400))
    }

    @Test func addingWorksRunningAndPausedAndIsNotRepeated() {
        var countdown = running()
        countdown.add(at: at(300))
        #expect(countdown.remaining(at: at(300)) == .seconds(360) && countdown.length == .seconds(660) && countdown.asked == .seconds(600))
        countdown.pauseOrResume(at: at(300))
        countdown.add(at: at(300))
        #expect(countdown.remaining(at: at(900)) == .seconds(420))
    }

    @Test func neverGoesPast24Hours() {
        var countdown = running(86_400)
        #expect(!countdown.canAdd(at: at(10)) && countdown.canAdd(at: at(60)))
        countdown.add(at: at(10))
        #expect(countdown.length == .seconds(86_400))
    }

    @Test func endsOnceAndSaysWhen() {
        var countdown = running()
        #expect(countdown.settle(at: at(599.9)) == nil)
        #expect(countdown.settle(at: at(900)) == at(600))
        #expect(countdown.isFinished && countdown.settle(at: at(901)) == nil && countdown.fraction(at: at(901)) == 1)
        let before = countdown
        countdown.pauseOrResume(at: at(902)); countdown.add(at: at(902))
        #expect(countdown == before)
        countdown.stop()
        #expect(countdown == Countdown() && countdown.fraction(at: at(0)) == 0)
    }

    @Test func writesTimes() {
        #expect(Duration.seconds(59 * 60 + 59).longClockText == "59:59" && Duration.seconds(5400).longClockText == "1:30:00" && Duration.seconds(86_399.2).longClockText == "24:00:00")
        #expect(Duration.seconds(5400).lengthText == "1 h 30 min" && Duration.seconds(90).lengthText == "1 min 30 s" && Duration.seconds(3601).lengthText == "1 h 1 s")
    }
}
