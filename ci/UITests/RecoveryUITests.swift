import XCTest

final class RecoveryUITests: XCTestCase {
    private let shots = ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp/shots"

    override func setUp() { continueAfterFailure = false }

    /// First run on an iPhone whose Health app holds a few weeks from a Series 7.
    func testRecoveryFromAppleHealth() throws {
        let seeder = XCUIApplication(bundleIdentifier: "com.example.seeder")
        seeder.launchEnvironment["NIGHTS"] = ProcessInfo.processInfo.environment["NIGHTS"] ?? "25"
        seeder.launch()
        allowHealth(in: seeder, "seeder")
        let status = seeder.staticTexts["status"]
        let done = expectation(for: NSPredicate(format: "label BEGINSWITH 'done' OR label BEGINSWITH 'failed'"), evaluatedWith: status)
        wait(for: [done], timeout: 180)
        print("SEEDER \(status.label)")
        XCTAssertTrue(status.label.hasPrefix("done"), status.label)
        let days = status.label.components(separatedBy: "back: ")[1].split(separator: " ").map { $0.split(separator: "/").map(String.init) }

        let app = XCUIApplication()
        app.launch()
        shot("1-onboarding")
        let connect = app.buttons["Connect Apple Health"]
        for _ in 0..<6 where !connect.isHittable { app.swipeUp() }
        connect.tap()
        allowHealth(in: app, "pulsr")

        for (back, day) in days.enumerated() {
            let recovery = app.staticTexts[day[0]].firstMatch
            let found = recovery.waitForExistence(timeout: back == 0 ? 90 : 15)
            shot("2-today-minus-\(back)")
            print("DAY -\(back) expected recovery/hrv/sleep \(day) found=\(found)")
            if !found { print(app.debugDescription) }
            XCTAssertTrue(found, "recovery \(day[0]) for day -\(back)")
            if back == 0 {
                recovery.tap()
                XCTAssertTrue(app.staticTexts["HEART RATE VARIABILITY"].waitForExistence(timeout: 20))
                XCTAssertTrue(app.staticTexts[day[1]].exists, "HRV \(day[1])")
                shot("3-recovery-detail")
                app.navigationBars.buttons.firstMatch.tap()
                _ = recovery.waitForExistence(timeout: 20)
            }
            if back + 1 < days.count { app.buttons["chevron.left"].firstMatch.exists ? app.buttons["chevron.left"].firstMatch.tap() : app.buttons["Back"].firstMatch.tap() }
        }
        app.buttons["Trends"].firstMatch.tap()
        if app.buttons["30 days"].waitForExistence(timeout: 15) { app.buttons["30 days"].tap() }
        sleep(2)
        shot("4-trends-30-days")
    }

    /// The first mornings: nothing in Health, then one night, then three.
    func testFirstDays() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        for nights in [0, 1, 3] {
            var expected = "–"
            if nights > 0 {
                let seeder = XCUIApplication(bundleIdentifier: "com.example.seeder")
                seeder.launchEnvironment["NIGHTS"] = "\(nights)"
                seeder.launch()
                if nights == 1 { allowHealth(in: seeder, "seeder") }
                let status = seeder.staticTexts["status"]
                let done = expectation(for: NSPredicate(format: "label BEGINSWITH 'done' OR label BEGINSWITH 'failed'"), evaluatedWith: status)
                wait(for: [done], timeout: 120)
                print("SEEDER \(nights) \(status.label)")
                guard status.label.hasPrefix("done") else { return XCTFail(status.label) }
                expected = String(status.label.components(separatedBy: "back: ")[1].split(separator: "/")[0])
            }
            app.launch()
            if nights == 0 {
                let connect = app.buttons["Connect Apple Health"]
                XCTAssertTrue(connect.waitForExistence(timeout: 60))
                for _ in 0..<6 where !connect.isHittable { app.swipeUp() }
                connect.tap()
                allowHealth(in: app, "pulsr")
            }
            let found = app.staticTexts[expected].firstMatch.waitForExistence(timeout: 60)
            sleep(5)   // the permission sheet and the first load are still settling
            report(app, "\(nights) nights, today")
            XCTAssertTrue(found, "recovery \(expected) with \(nights) nights")
            for screen in ["RECOVERY", "SLEEP", "STRAIN", "STRESS", "HEALTH MONITOR", "BODY AGE"] {
                let link = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", screen, screen + " ·")).firstMatch
                let back = app.navigationBars.buttons.firstMatch
                for _ in 0..<5 where !link.isHittable { app.swipeUp() }
                for _ in 0..<3 where !back.exists && link.isHittable { link.tap(); _ = back.waitForExistence(timeout: 10) }
                XCTAssertEqual(app.state, .runningForeground, screen)
                XCTAssertTrue(back.exists, "\(screen) did not open with \(nights) nights")
                guard back.exists else { continue }
                report(app, "\(nights) nights, \(screen)")
                back.tap()
                _ = link.waitForExistence(timeout: 10)
            }
            for tab in ["Trends", "Journal", "Coach"] {
                for _ in 0..<2 where !app.buttons[tab].firstMatch.isHittable { app.swipeDown() }
                app.buttons[tab].firstMatch.tap()
                sleep(2)
                report(app, "\(nights) nights, \(tab)")
                XCTAssertEqual(app.state, .runningForeground, tab)
            }
        }
    }

    private func report(_ app: XCUIApplication, _ screen: String) {
        func walk(_ s: XCUIElementSnapshot) -> [String] {
            (s.elementType == .staticText && !s.label.isEmpty ? [s.label] : []) + s.children.flatMap(walk)
        }
        let texts = (try? app.snapshot()).map { walk($0) } ?? ["no snapshot"]
        print("SCREEN \(screen): " + texts.joined(separator: " | ").replacingOccurrences(of: "\n", with: " "))
    }

    private func allowHealth(in app: XCUIApplication, _ name: String) {
        let hosts = [app, XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService"), XCUIApplication(bundleIdentifier: "com.apple.springboard")]
        func find(_ labels: [String]) -> XCUIElement? {
            let match = NSPredicate(format: "label IN %@", labels)
            for host in hosts where host.state != .notRunning {
                for query in [host.buttons, host.switches, host.cells, host.staticTexts] {
                    let e = query.matching(match).firstMatch
                    if e.exists { return e }
                }
            }
            return nil
        }
        let deadline = Date.now.addingTimeInterval(60)
        while find(["Turn On All", "Turn All Categories On"]) == nil, Date.now < deadline { usleep(500_000) }
        shot("0-permission-\(name)")
        guard let all = find(["Turn On All", "Turn All Categories On"]) else {
            print("NO PERMISSION SHEET\n" + hosts.filter { $0.state != .notRunning }.map(\.debugDescription).joined(separator: "\n----\n"))
            return XCTFail("no permission sheet for \(name)")
        }
        all.tap()
        guard let allow = find(["Allow"]) else { print(app.debugDescription); return XCTFail("no Allow button") }
        allow.tap()
    }

    private func shot(_ name: String) {
        try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
    }
}
