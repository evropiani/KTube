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

        away()
        open("ktube://channel/UCSMOQeBJ2RAnuFungnQOxLg"); shot("07-channel-link")
        check("mini player after a channel link", mini(), true)
        away(); back()
        check("mini player after coming back again", mini(), false)
        away()
        open("ktube://results?search_query=blender"); shot("08-search-link")
        check("mini player after a search link", mini(), true)

        let pause = app.buttons["Pause"].firstMatch
        if pause.waitForExistence(timeout: 4) { pause.tap() } else { say("no Pause button") }
        sleep(1)
        away(); back(); shot("09-paused")
        check("mini player after coming back with the video paused", mini(), true)
        let play = app.buttons["Play"].firstMatch
        if play.waitForExistence(timeout: 4) { play.tap() }
        sleep(1)

        // The switch, in Settings.
        open("ktube://channel/UCSMOQeBJ2RAnuFungnQOxLg")
        // Off the search, off the channel's page, then Home itself.
        for _ in 0..<3 where !(app.buttons["Settings"].firstMatch.exists && app.buttons["Settings"].firstMatch.isHittable) {
            let home = app.buttons["Home"].firstMatch
            if home.exists, home.isHittable { home.tap() }
            sleep(2)
        }
        shot("10-home")
        if app.buttons["Settings"].firstMatch.waitForExistence(timeout: 6) {
            let all = app.buttons.matching(NSPredicate(format: "label == 'Settings'")).allElementsBoundByIndex
            say("Settings buttons: \(all.map { "\($0.frame) \($0.isHittable)" })")
            if let settings = all.first(where: { $0.isHittable }) { settings.tap() } else {
                let frame = all[0].frame
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            }
            sleep(2)
            app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playback'")).firstMatch.tap(); sleep(2)
            let toggle = app.switches["Open on the video"].firstMatch
            for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { app.swipeUp(velocity: .slow); sleep(1) }
            shot("10-settings")
            if toggle.exists {
                toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
                sleep(1)
                say("the switch is now \(toggle.value ?? "?")")
                shot("11-switched-off")
                away(); back(); shot("12-back-switched-off")
                check("mini player with the switch off", mini(), true)
            } else { say("FAIL no switch found"); failures += 1 }
        } else { say("FAIL no Settings button"); shot("10-no-settings"); failures += 1 }
        XCTAssertEqual(failures, 0)
    }
}
