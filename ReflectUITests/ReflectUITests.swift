//
//  ReflectUITests.swift
//  ReflectUITests
//
//  Does every common task by real taps, runs Apple's accessibility audit,
//  walks the screen with VoiceOver, and checks the layout on every shape.
//  Common tasks: open to a card, read it, get the next one, turn ambient
//  mode on and off, answer the question about the screen.
//

import XCTest

// ========== BLOCK 1: helpers - START ==========
@MainActor
class ReflectUITestCase: XCTestCase {
    static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"
    let ambientOn = "Ambient mode on"

    override func setUp() async throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    /// Set by the Duo tests: Apple's model, writing cards on the same Mac, can
    /// slow a fold to several seconds, in Apple's Settings app too.
    var withoutModel = false

    /// Opens the app with ambient mode off, whatever the last test left.
    func launch(textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        if withoutModel { app.launchEnvironment["REFLECT_NO_MODEL"] = "1" }
        app.launch()
        XCTAssertTrue(card(app).waitForExistence(timeout: 20))
        sleep(8)      // see hold()
        if value(app) == ambientOn { card(app).tap() }
        XCTAssertEqual(value(app), "")
        return app
    }

    func card(_ app: XCUIApplication) -> XCUIElement { app.buttons.firstMatch }
    func value(_ app: XCUIApplication) -> String { card(app).value as? String ?? "" }

    /// Longer than the 0.6 seconds needed, because a person holds until
    /// something happens. While Apple's model writes the first cards it uses
    /// the Mac's own processor, and the simulator froze for up to 5.7 seconds
    /// at a time. With the model off it never froze.
    func hold(_ app: XCUIApplication) { card(app).press(forDuration: 5) }

    func turnAmbientOn(_ app: XCUIApplication, answer: String) {
        hold(app)
        XCTAssertTrue(app.alerts["Keep the screen on?"].waitForExistence(timeout: 5))
        app.alerts.buttons[answer].tap()
        expectation(for: NSPredicate(format: "value == %@", ambientOn), evaluatedWith: card(app))
        waitForExpectations(timeout: 5)
    }

    func picture(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func note(_ name: String, _ text: String) {
        let a = XCTAttachment(string: text)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
// ========== BLOCK 1: helpers - END ==========

// ========== BLOCK 2: tasks and audit - START ==========
final class TaskTests: ReflectUITestCase {

    func testTapsDrawNewCards() {
        let app = launch()
        for _ in 0..<5 {
            let before = card(app).label
            XCTAssertFalse(before.isEmpty)
            card(app).tap()
            expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: card(app))
            waitForExpectations(timeout: 5)
        }
    }

    func testAmbientModeEitherAnswer() {
        let app = launch()
        for answer in ["Keep Screen On", "Not Now"] {
            turnAmbientOn(app, answer: answer)
            let before = card(app).label
            expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: card(app))
            waitForExpectations(timeout: 40)              // changes by itself
            XCTAssertEqual(value(app), ambientOn)
            hold(app)             // off without a question
            expectation(for: NSPredicate(format: "value == ''"), evaluatedWith: card(app))
            waitForExpectations(timeout: 5)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        turnAmbientOn(app, answer: "Not Now")
        card(app).tap()                                   // a tap also ends it
        expectation(for: NSPredicate(format: "value == ''"), evaluatedWith: card(app))
        waitForExpectations(timeout: 5)
    }

    /// A long press must never be taken for a tap, even at the largest text.
    func testLongPressAtLargestText() {
        let app = launch(textSize: Self.largestText)
        for _ in 0..<6 {
            let before = card(app).label
            turnAmbientOn(app, answer: "Not Now")
            XCTAssertEqual(card(app).label, before)
            hold(app)
            expectation(for: NSPredicate(format: "value == ''"), evaluatedWith: card(app))
            waitForExpectations(timeout: 5)
        }
    }

    func testCardsWaitForTheAnswer() {
        let app = launch()
        let before = card(app).label
        hold(app)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        sleep(33)
        app.alerts.buttons["Not Now"].tap()
        XCTAssertEqual(card(app).label, before)
        card(app).tap()
    }

    func testAppleAudit() throws {
        for size in [nil, Self.largestText] {
            let app = launch(textSize: size)
            for state in ["card", "question", "ambient"] {
                if state == "question" {
                    hold(app)
                    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
                } else if state == "ambient" {
                    app.alerts.buttons["Not Now"].tap()
                    sleep(1)
                }
                var found: [String] = []
                try app.performAccessibilityAudit { issue in
                    // Apple's own pop-up does grow with the text (see the layout
                    // pictures), but the audit doubts its labels.
                    if state == "question", issue.auditType == .dynamicType { return true }
                    found.append("\(issue.compactDescription) | \(issue.element?.label ?? "-") | \(issue.detailedDescription)")
                    return true
                }
                note("audit \(size ?? "usual") \(state)", found.joined(separator: "\n"))
                XCTAssertEqual(found, [], "\(size ?? "usual") \(state)")
            }
            card(app).tap()
        }
    }
}
// ========== BLOCK 2: tasks and audit - END ==========

// ========== BLOCK 3: VoiceOver walk - START ==========
final class VoiceOverTests: ReflectUITestCase {

    override func tearDown() async throws {
        if #available(iOS 27.0, *) { try? XCUIDevice.shared.voiceOverService.disable() }
    }

    /// Everything VoiceOver says from the first item to the last. At either end
    /// it stays put and repeats itself, so a repeat means the end. Two
    /// neighbors can share the same words, so one more step makes sure.
    @available(iOS 27.0, *)
    private func walk(_ voice: XCUIVoiceOverService, _ state: String) throws -> [String] {
        var last = try voice.currentSpeech().utterance
        for _ in 0..<20 {
            let said = try voice.moveBackward().utterance
            if said == last { break }
            last = said
        }
        var heard = [last]
        for _ in 0..<20 {
            let said = try voice.moveForward().utterance
            if said == heard.last {
                let next = try voice.moveForward().utterance
                if next == said { return heard }
                heard.append(said)
                heard.append(next)
            } else if heard.count > 1, said == heard[0] {
                return heard                              // went round to the start
            } else {
                heard.append(said)
            }
        }
        XCTFail("\(state): the walk never reached the end")
        return heard
    }

    func testVoiceOverWalk() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs iOS 27") }
        let app = launch()
        let voice = XCUIDevice.shared.voiceOverService
        for state in ["card", "question", "ambient"] {
            if state == "question" {
                hold(app)
                XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
            } else if state == "ambient" {
                app.alerts.buttons["Not Now"].tap()
                sleep(1)
            }
            try voice.enable()
            sleep(3)
            var heard = try walk(voice, state)
            if state == "ambient" {
                // Stay put while a card changes by itself, and note what is said.
                let before = card(app).label
                expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: card(app))
                waitForExpectations(timeout: 40)
                sleep(1)
                heard.append("after a change: \(try voice.currentSpeech().utterance)")
                heard.append("the new card is: \(card(app).label)")
            }
            try voice.disable()
            sleep(2)
            let all = heard.joined(separator: "\n")
            note("walk \(state)", all)
            let expected = state == "question"
                ? ["Keep the screen on", "plug in if you can", "Keep Screen On", "Not Now"]
                : [state == "ambient" ? ambientOn : "Button"]
            for words in expected {
                XCTAssertTrue(all.localizedCaseInsensitiveContains(words), "\(state): never heard \(words)")
            }
        }
        card(app).tap()
    }
}
// ========== BLOCK 3: VoiceOver walk - END ==========

// ========== BLOCK 4: layout on every shape - START ==========
final class LayoutTests: ReflectUITestCase {

    func testUprightAndSideways() {
        var posture = "flat"
        if #available(iOS 27.1, *), XCUIDevice.shared.hinge != nil { posture = "open" } // a Duo rests open
        for size in [nil, Self.largestText] { checkBothWays(posture, size) }
    }

    func testDuoOpen() throws { try checkDuo("open", angle: .pi) }
    func testDuoHalfOpen() throws { try checkDuo("half open", angle: 2.0) }
    func testDuoClosed() throws { try checkDuo("closed", angle: 0) }
    /// Standing like a tent: the outer screen is the lit one.
    func testDuoTent() throws { try checkDuo("tent", angle: .pi / 3) }

    /// On a desk in tent position, as Mark would use it: opened, stood up,
    /// ambient mode on with the screen kept on, then left alone for four minutes.
    /// The hinge is on top, so the outer screen is sideways.
    func testDuoTentAmbientLeft() throws { try leaveInTent(.landscapeLeft) }
    func testDuoTentAmbientRight() throws { try leaveInTent(.landscapeRight) }

    private func leaveInTent(_ turn: UIDeviceOrientation) throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("no hinge") }
        addTeardownBlock { @MainActor in hinge.angle = .pi }
        withoutModel = true
        let app = launch()
        hinge.angle = .pi / 3
        sleep(12)
        XCUIDevice.shared.orientation = turn
        XCTAssertTrue(settled(app, turn, innerScreen: false))
        hold(app)
        let keepOn = app.alerts.buttons["Keep Screen On"]
        XCTAssertTrue(keepOn.waitForExistence(timeout: 5))
        keepOn.tap()
        sleep(3)
        var seen: [String] = []
        for second in stride(from: 0, to: 240, by: 20) {
            let window = app.windows.firstMatch.frame
            XCTAssertEqual(value(app), ambientOn)
            XCTAssertEqual(card(app).frame, window)
            XCTAssertGreaterThan(window.width, window.height)
            if seen.last != card(app).label { seen.append(card(app).label) }
            picture("tent ambient \(turn.rawValue) \(String(format: "%03d", second))s")
            sleep(20)
        }
        XCTAssertGreaterThanOrEqual(seen.count, 6, "\(seen)")
        XCTAssertEqual(Set(seen).count, seen.count, "\(seen)")
    }

    private func checkDuo(_ posture: String, angle: Double) throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("no hinge") }
        addTeardownBlock { @MainActor in hinge.angle = .pi }
        withoutModel = true
        _ = launch()                                      // open it, then fold, as a person would
        hinge.angle = angle
        sleep(12)                                         // the lit screen changes over
        for size in [nil, Self.largestText] { checkBothWays(posture, size) }
    }

    /// Waits until the window has the shape this turn should give and its size
    /// reads the same twice, a second apart. The Duo's inner screen is the wide
    /// one when the phone is upright. Upside down may be ignored, so there only
    /// the steady size counts.
    private func settled(_ app: XCUIApplication, _ turn: UIDeviceOrientation, innerScreen: Bool) -> Bool {
        let wide = turn.isLandscape != innerScreen
        var last = CGRect.null
        for _ in 0..<20 {
            let now = app.windows.firstMatch.frame
            let rightShape = turn == .portraitUpsideDown || (now.width > now.height) == wide
            if rightShape, now == last { return true }
            last = now
            sleep(1)
        }
        return false
    }

    private func checkBothWays(_ posture: String, _ size: String?) {
        for turn in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown] {
            XCUIDevice.shared.orientation = turn
            let app = launch(textSize: size)
            let what = "\(posture) turned \(turn.rawValue) \(size == nil ? "usual" : "largest")"
            guard settled(app, turn, innerScreen: ["open", "half open"].contains(posture)) else {
                picture("\(what) never settled")
                XCTFail("the turn never settled: \(what)")
                continue
            }
            XCTAssertEqual(card(app).frame, app.windows.firstMatch.frame, what)   // no black bars
            picture(what)
            hold(app)
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), what)
            sleep(1)
            picture("\(what) question")
            let notNow = app.alerts.buttons["Not Now"]
            for _ in 0..<4 where !notNow.isHittable {     // sideways at the largest text
                // A slow drag: a quick swipe can count as pressing the button.
                let start = app.alerts.buttons["Keep Screen On"]
                    .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05,
                            thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)),
                            withVelocity: .slow, thenHoldForDuration: 0.3)
                sleep(1)
                picture("\(what) question scrolled")
            }
            XCTAssertTrue(notNow.isHittable, what)
            notNow.tap()
            card(app).tap()
        }
    }

    /// Opening and closing the phone keeps the card and ambient mode.
    func testDuoFoldingKeepsYourPlace() throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("no hinge") }
        addTeardownBlock { @MainActor in hinge.angle = .pi }
        hinge.angle = .pi
        sleep(3)
        let app = launch()
        turnAmbientOn(app, answer: "Keep Screen On")
        let before = card(app).label
        for angle in [2.0, .pi / 3, .pi] {
            hinge.angle = angle
            sleep(3)
            XCTAssertEqual(card(app).label, before)
            XCTAssertEqual(value(app), ambientOn)
        }
        card(app).tap()
    }
}
// ========== BLOCK 4: layout on every shape - END ==========

// ========== BLOCK 5: store footage - START ==========
/// Not a check: draws cards slowly while the screen is recorded for the App
/// Store videos. Run it by name.
final class StoreFootage: ReflectUITestCase {
    func testDrawCardsSlowly() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STORE_FOOTAGE"] == "1", "only when recording")
        let app = launch()
        for _ in 0..<8 { sleep(4); card(app).tap() }
        sleep(4)
    }
}
// ========== BLOCK 5: store footage - END ==========
