import XCTest
import ConfigKit
@testable import DockKit

final class SmartBadgeTests: XCTestCase {
    typealias S = SmartBadges
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let calendar = SmartBadges.App(path: "/System/Applications/Calendar.app", bundleID: "com.apple.iCal", running: false)
    let zoom = SmartBadges.App(path: "/Applications/zoom.us.app", bundleID: "us.zoom.xos", running: true)
    let mail = SmartBadges.App(path: "/System/Applications/Mail.app", bundleID: "com.apple.mail", running: true)

    func event(in seconds: TimeInterval, _ text: String = "") -> SmartBadges.Event {
        .init(start: now.addingTimeInterval(seconds), text: text)
    }

    func testMeetingURLDetection() {
        XCTAssertTrue(S.isVideoMeeting("https://us02web.zoom.us/j/123"))
        XCTAssertTrue(S.isVideoMeeting("Join: https://teams.microsoft.com/l/meetup-join/x"))
        XCTAssertTrue(S.isVideoMeeting("MEET.GOOGLE.COM/abc-defg-hij"))
        XCTAssertTrue(S.isVideoMeeting("acme.webex.com/meet/bob"))
        XCTAssertFalse(S.isVideoMeeting("Meeting room 4, weekly meeting"))
        XCTAssertFalse(S.isVideoMeeting(""))
    }

    func testCountdownText() {
        XCTAssertEqual(S.minutesUntil(now.addingTimeInterval(250), now: now), 5)
        XCTAssertEqual(S.minutesUntil(now.addingTimeInterval(60), now: now), 1)
        XCTAssertEqual(S.minutesUntil(now.addingTimeInterval(-30), now: now), 0)
        XCTAssertEqual(SmartMark.meeting(minutes: 5, video: true).text, "5m")
        XCTAssertEqual(SmartMark.meeting(minutes: 0, video: false).text, "now")
        XCTAssertNil(SmartMark.notResponding.text)
    }

    func testHungAppGetsMarkAndWinsOverMeeting() {
        let marks = S.marks(apps: [mail, zoom], hung: [mail.path, zoom.path],
                            events: [event(in: 120, "zoom.us/j/1")], now: now)
        XCTAssertEqual(marks[mail.path], .notResponding)
        XCTAssertEqual(marks[zoom.path], .notResponding)
    }

    func testVideoMeetingMarksCalendarAndRunningCallApp() {
        let marks = S.marks(apps: [calendar, zoom, mail], hung: [], events: [event(in: 290, "https://zoom.us/j/9")], now: now)
        XCTAssertEqual(marks[calendar.path], .meeting(minutes: 5, video: true))
        XCTAssertEqual(marks[zoom.path], .meeting(minutes: 5, video: true))
        XCTAssertNil(marks[mail.path])
    }

    func testPlainMeetingOnlyMarksCalendar() {
        let marks = S.marks(apps: [calendar, zoom], hung: [], events: [event(in: 60, "Room 4")], now: now)
        XCTAssertEqual(marks[calendar.path], .meeting(minutes: 1, video: false))
        XCTAssertNil(marks[zoom.path])
    }

    func testCallAppNotRunningOrEventTooFarGetsNothing() {
        let closedZoom = SmartBadges.App(path: zoom.path, bundleID: zoom.bundleID, running: false)
        XCTAssertTrue(S.marks(apps: [closedZoom], hung: [], events: [event(in: 60, "zoom.us")], now: now).isEmpty)
        XCTAssertTrue(S.marks(apps: [calendar, zoom], hung: [], events: [event(in: 11 * 60, "zoom.us")], now: now).isEmpty)
        XCTAssertTrue(S.marks(apps: [calendar], hung: [], events: [event(in: -5 * 60)], now: now).isEmpty)
    }

    func testAccessibilityText() {
        XCTAssertEqual(SmartMark.notResponding.accessibilityText, "not responding")
        XCTAssertEqual(SmartMark.meeting(minutes: 1, video: true).accessibilityText, "video meeting in 1 minute")
        XCTAssertEqual(SmartMark.meeting(minutes: 0, video: false).accessibilityText, "meeting starting now")
        XCTAssertEqual(DockItemCell.accessibilityLabel(name: "Mail", badge: "3", mark: .notResponding),
                       "Mail, 3 unread, not responding")
        XCTAssertEqual(DockItemCell.accessibilityLabel(name: "Mail", badge: "", mark: nil), "Mail")
    }

    func testExtrasDecodeDefaultsSmartBadgesOn() throws {
        let old = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"dotPerWindow":true}"#.utf8))
        XCTAssertTrue(old.smartBadges)
        let off = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"smartBadges":false}"#.utf8))
        XCTAssertFalse(off.smartBadges)
        let junk = try JSONDecoder().decode(DockExtras.self, from: Data(#"{"smartBadges":"yes"}"#.utf8))
        XCTAssertTrue(junk.smartBadges)
    }

    @MainActor
    func testProbesOnlyShownAppsThatAreNotHidden() {
        let running: [(path: String, pid: pid_t, hidden: Bool)] = [
            ("/A.app", 10, false), ("/B.app", 11, true), ("/C.app", 12, false)]
        XCTAssertEqual(S.probeTargets(running: running, shown: ["/A.app", "/B.app"]), ["/A.app": 10])
        XCTAssertEqual(S.interval, 20)
    }

    func testProbeOnlyAddsRestsNeverClearsOthers() {
        let backoff = AXBackoff()
        backoff.record(42, timedOut: true)            // set by previews or the taskbar
        S.noteProbe(42, timedOut: false, backoff: backoff)
        XCTAssertTrue(backoff.isResting(42))
        S.noteProbe(43, timedOut: true, backoff: backoff)
        XCTAssertTrue(backoff.isResting(43))
    }
}
