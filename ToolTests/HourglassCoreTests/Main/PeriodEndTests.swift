import Testing
import HourglassCore

@Test(arguments: [
    (Period.session, Period.shortBreak, 60, "Session finished", "Time for a 1-minute break.", "Start Break"),
    (.session, .longBreak, 900, "Session finished", "Time for a 15-minute long break.", "Start Break"),
    (.shortBreak, .session, 1200, "Break finished", "Ready for a 20-minute session.", "Start Session"),
    (.longBreak, .session, 1200, "Break finished", "Ready for a 20-minute session.", "Start Session"),
])
func wording(finished: Period, next: Period, seconds: Int, title: String, message: String, button: String) {
    let end = PeriodEnd(finished: finished, next: next, nextLength: .seconds(seconds))
    #expect(end.title == title)
    #expect(end.message == message)
    #expect(end.startTitle == button)
}
