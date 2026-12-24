import XCTest

/** Coming back to KTube while a video plays, links that come in, a paused video, and the switch. */
final class ReturnTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private lazy var out = URL(fileURLWithPath: env["SHOTS"] ?? "/tmp/probe")
    private lazy var app = XCUIApplication(bundleIdentifier: env["TARGET"]!)
    private var said = ""
    private var failures = 0

    private func say(_ text: String) {
        said += "RETURN \(text)\n"
        try? said.write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }
    private func shot(_ step: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("return-\(step).png"))
    }
    private func check(_ what: String, _ is_: Bool, _ wanted: Bool) {
        if is_ != wanted { failures += 1 }
        say("\(is_ == wanted ? "ok  " : "FAIL") \(what): \(is_) (wanted \(wanted))")
    }
    private func mini() -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open the player'")).firstMatch.waitForExistence(timeout: 4)
    }
    private func away(_ step: String? = nil) {
        XCUIDevice.shared.press(.home)
        sleep(4)
        if let step { shot(step) }
    }
    private func back() { app.activate(); sleep(2) }
    private func open(_ link: String) {
        XCUIDevice.shared.system.open(URL(string: link)!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if ask.waitForExistence(timeout: 4) { ask.tap() }
        sleep(4)
    }
    /** A tap where it is: the player's page behind makes XCTest think that nothing can be tapped. */
    private func press(_ what: XCUIElement, x: CGFloat = 0.5) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: what.frame.minX + what.frame.width * x, dy: what.frame.midY)).tap()
    }
    private func shrink() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        sleep(2)
    }

    func testReturn() throws {
        app.activate()
        sleep(2)
        shot("01-before")
        check("mini player before leaving", mini(), true)
        away("02-home-from-mini")
        back(); shot("03-back")
        check("mini player after coming back", mini(), false)
        away("04-home-from-page")
        back(); shot("05-back-from-page")
        check("mini player after leaving from the page", mini(), false)
        shrink(); shot("06-shrunk")
        check("mini player after swiping the video down", mini(), true)

        // Only the switch this time: off, then on again.
        let toggle = app.switches["Open on the video"].firstMatch
        let gears = app.buttons.matching(NSPredicate(format: "label == 'Settings'")).allElementsBoundByIndex
        say("Settings buttons: \(gears.map { "\($0.frame) \($0.isHittable)" })")
        if let gear = gears.first(where: { $0.isHittable }) ?? gears.first {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: gear.frame.midX, dy: gear.frame.midY)).tap(); sleep(3)
            shot("07-settings")
            press(app.buttons["Playback"].firstMatch); sleep(2)
            for _ in 0..<5 where !(toggle.exists && toggle.frame.maxY < app.frame.height * 0.75) { app.swipeUp(velocity: .slow); sleep(1) }
            shot("08-playback")
        }
        check("the switch is there", toggle.exists, true)
        for wanted in [true, false] where toggle.exists {
            press(toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle, x: 0.93)
            sleep(1)
            say("the switch is now \(toggle.value ?? "?")")
            away(); back(); shot(wanted ? "09-off" : "10-on")
            check(wanted ? "mini player with the switch off" : "mini player with the switch on", mini(), wanted)
        }
        XCTAssertEqual(failures, 0)
    }
}
