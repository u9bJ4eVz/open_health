import XCTest

final class HealthNavigationUITests:XCTestCase {
    private func capture(_ name:String) {
        let shot=XCUIApplication().screenshot()
        let folder=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("health47-screens")
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try? shot.pngRepresentation.write(to:folder.appendingPathComponent(name+".png"))
        let attachment=XCTAttachment(screenshot:shot)
        attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
    }
    private func reveal(_ element:XCUIElement,in app:XCUIApplication) {
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
    }
    func testLiveRedesignAndDebtScreens() {
        continueAfterFailure=false
        let app=XCUIApplication();app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout:30))
        XCTAssertFalse(app.navigationBars["Health Access"].exists)
        capture("Today")
        let debt=app.buttons["sleep-debt-details"]
        reveal(debt,in:app);XCTAssertTrue(debt.isHittable);debt.tap()
        let total=app.segmentedControls.buttons["Total sleep"]
        XCTAssertTrue(total.waitForExistence(timeout:10))
        capture("Debt cumulative")
        total.tap();XCTAssertTrue(total.isSelected);capture("Debt total sleep")
        let readings=app.buttons["Dated readings"]
        XCTAssertTrue(readings.exists);readings.tap();capture("Debt dated readings")
        app.navigationBars.buttons["Done"].tap()
        app.tabBars.buttons["Vitals"].tap()
        XCTAssertTrue(app.descendants(matching:.any)["vitals-date"].waitForExistence(timeout:10))
        capture("Vitals Sleep")
        let signals=app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Stages and signals")).firstMatch
        reveal(signals,in:app);XCTAssertTrue(signals.isHittable);signals.tap()
        XCTAssertTrue(app.navigationBars["Stages and signals"].waitForExistence(timeout:10));capture("Stages and signals")
        XCTAssertFalse(app.navigationBars["Health Access"].exists,"Automatic Health export must not present consent during navigation")
        let back=app.navigationBars.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout:5));back.tap()
        app.scrollViews.firstMatch.swipeDown();app.scrollViews.firstMatch.swipeDown()
        capture("Returned Sleep")
        let activity=app.buttons["Activity"]
        // The section control is pinned near the top; return to the beginning if needed.
        if !activity.isHittable { for _ in 0..<12 { app.swipeDown();if activity.isHittable { break } } }
        let visible=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND hittable == true"),object:activity)
        XCTAssertEqual(XCTWaiter.wait(for:[visible],timeout:5),.completed)
        activity.tap();capture("Vitals Activity")
        let body=app.segmentedControls.buttons["Body"];body.tap();capture("Vitals Body")
        app.tabBars.buttons["My Health"].tap()
        XCTAssertTrue(app.descendants(matching:.any)["history-range"].waitForExistence(timeout:10));capture("My Health")
        app.tabBars.buttons["Today"].tap()
        let settings=app.buttons["Settings and ring diagnostics"]
        XCTAssertTrue(settings.exists);settings.tap()
        XCTAssertTrue(app.navigationBars["Your ring"].waitForExistence(timeout:10))
        app.navigationBars.buttons["Done"].tap()
        app.buttons["Profile and Apple Health settings"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout:10));capture("Profile")
        app.navigationBars.buttons["Cancel"].tap()
    }
    func testLargestTextSizeKeepsTabsUsable() {
        let app=XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        for title in ["Vitals","My Health","Today"] {
            let tab=app.tabBars.buttons[title]
            XCTAssertTrue(tab.waitForExistence(timeout:30));tab.tap();XCTAssertTrue(tab.isSelected)
        }
    }
    func testActivityShowsMovementOutsideWorkouts() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["Vitals"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Vitals"].tap()
        app.segmentedControls.buttons["Activity"].tap()
        let other = app.descendants(matching: .any)["other-movement-heading"].firstMatch
        reveal(other, in: app); XCTAssertTrue(other.isHittable)
        capture("Other movement")
        let workouts = app.descendants(matching: .any)["workout-heading"].firstMatch
        reveal(workouts, in: app); XCTAssertTrue(workouts.isHittable)
        capture("Movement and workouts")
        XCTAssertFalse(app.navigationBars["Health Access"].exists)
    }
    func testLiveSleepHistoryAndAdjustment() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 30))
        let nap = app.buttons["nap-session"].firstMatch
        reveal(nap, in: app)
        XCTAssertTrue(nap.isHittable); nap.tap()
        XCTAssertTrue(app.navigationBars["Nap"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "asleep · goal")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Sleep Score"].exists)
        capture("Nap detail")
        let napBack = app.navigationBars["Nap"].buttons["Today"]
        if napBack.exists { napBack.tap() }
        else { app.navigationBars["Nap"].buttons["Back"].tap() }
        app.tabBars.buttons["Vitals"].tap()
        let adjust = app.buttons["sleep-window-adjust"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 20))
        // Save the current window, verify the live refresh, then restore automatic
        // bounds. This changes no recorded ring events or Health permissions.
        let initialAutomatic = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Automatic"), object: adjust)
        XCTAssertEqual(XCTWaiter.wait(for: [initialAutomatic], timeout: 90), .completed)
        reveal(adjust, in: app); adjust.tap()
        let apply = app.buttons["sleep-window-apply"]; reveal(apply, in: app); apply.tap()
        let edited = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Edited"), object: adjust)
        XCTAssertEqual(XCTWaiter.wait(for: [edited], timeout: 90), .completed)
        capture("Applied sleep adjustment")
        reveal(adjust, in: app); adjust.tap()
        let reset = app.buttons["sleep-window-reset"]
        reveal(reset, in: app); reset.tap()
        let automatic = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Automatic"), object: adjust)
        XCTAssertEqual(XCTWaiter.wait(for: [automatic], timeout: 90), .completed)
        XCTAssertFalse(app.navigationBars["Health Access"].exists)
        capture("Restored automatic sleep window")
    }
}
