import XCTest
final class KeypadTests: XCTestCase {
    @MainActor func testLiveTaskIsSeparate() {
        let app = XCUIApplication()
        app.launch()
        let greeting = app.staticTexts["Welcome, Anish!"]
        let question = app.staticTexts["What can we work on today?"]
        XCTAssertTrue(greeting.waitForExistence(timeout:6))
        XCTAssertTrue(question.exists)
        XCTAssertEqual(greeting.frame.midX,app.frame.midX,accuracy:2)
        XCTAssertEqual(question.frame.midX,app.frame.midX,accuracy:2)
        XCTAssertLessThan(greeting.frame.maxY,question.frame.minY)
        XCTAssertEqual(greeting.frame.union(question.frame).midY,app.frame.midY,accuracy:1)
        XCTAssertFalse(app.buttons["live.go"].isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "LiveTask"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(app.staticTexts["What should I do?"].exists)
        for tool in ["Maps","Notes","Camera","Web","Clock","Rides"] {
            XCTAssertFalse(app.buttons["live." + tool].exists)
        }
        XCTAssertFalse(app.buttons["live.allowed"].exists)
        XCTAssertFalse(app.staticTexts["ios-use"].exists)
        XCTAssertFalse(app.staticTexts["In memory only · Apps receive their searches."].exists)
        XCTAssertFalse(app.buttons["labs"].exists)
        let history = app.buttons["Chat history"]
        let newChat = app.buttons["New chat"]
        XCTAssertTrue(history.exists && newChat.exists)
        XCTAssertGreaterThanOrEqual(history.frame.width, 44)
        XCTAssertGreaterThanOrEqual(newChat.frame.width, 44)
        XCTAssertEqual(history.frame.size, newChat.frame.size)
        XCTAssertEqual(history.frame.midY, newChat.frame.midY, accuracy:1)
        XCTAssertEqual(app.buttons["live.model"].frame.midX, app.frame.midX, accuracy:2)
    }
}

extension KeypadTests {
    @MainActor func testChatAndTrace() {
        let app = XCUIApplication()
        // Exercise offline behavior without requiring a ChatGPT account.
        app.launchArguments += ["-ios-use.chatEngine.v2","apple"]
        app.launch()
        let input = app.descendants(matching:.any).matching(identifier:"live.prompt").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:6))
        let send = app.buttons["live.go"]
        XCTAssertLessThanOrEqual(app.frame.maxY - send.frame.maxY, 30)
        input.tap()
        input.typeText("Book a ride")
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY)
        }
        app.buttons["live.go"].tap()
        XCTAssertTrue(app.staticTexts["live.status"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Book a ride"].exists)
        XCTAssertFalse(app.staticTexts["Welcome, Anish!"].exists)
        XCTAssertFalse(app.staticTexts["What can we work on today?"].exists)
        input.tap()
        input.typeText("Open Clock")
        app.buttons["live.go"].tap()
        let calls = app.descendants(matching:.any).matching(identifier:"chat.tools").firstMatch
        XCTAssertTrue(calls.waitForExistence(timeout:8))
        calls.tap()
        XCTAssertTrue(app.staticTexts["Reading your request…"].firstMatch.waitForExistence(timeout:3))
        XCTAssertTrue(app.staticTexts["Book a ride"].exists)
        XCTAssertTrue(app.buttons["New chat"].wait(for:\.isEnabled,toEqual:true,timeout:12))
        app.buttons["New chat"].tap()
        XCTAssertFalse(app.buttons["Clear chat"].exists)
        XCTAssertTrue(app.staticTexts["Welcome, Anish!"].waitForExistence(timeout:4))
        XCTAssertTrue(app.staticTexts["What can we work on today?"].exists)
        XCTAssertFalse(app.staticTexts["Book a ride"].exists)
    }
}

extension KeypadTests {
    @MainActor func testHistoryReopensAndDeletesAcrossLaunches() {
        let app = XCUIApplication()
        // Exercise offline behavior without requiring a ChatGPT account.
        app.launchArguments += ["-ios-use.chatEngine.v2","apple"]
        app.launch()
        let input = app.descendants(matching:.any).matching(identifier:"live.prompt").firstMatch
        let history = app.buttons["Chat history"]
        func send(_ text:String) {
            XCTAssertTrue(input.waitForExistence(timeout:6))
            input.tap()
            input.typeText(text)
            let send = app.buttons["live.go"]
            XCTAssertTrue(send.wait(for:\.isEnabled,toEqual:true,timeout:3))
            XCTAssertEqual(input.value as? String,text)
            XCTAssertTrue(send.wait(for:\.isHittable,toEqual:true,timeout:3))
            XCTAssertEqual(send.frame.width,44,accuracy:1)
            XCTAssertGreaterThanOrEqual(send.frame.minX,input.frame.maxX)
            send.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
            if !app.staticTexts[text].waitForExistence(timeout:5) {
                add(XCTAttachment(screenshot:app.screenshot()))
                XCTFail("Sent message missing in conversation")
            }
            XCTAssertTrue(history.wait(for:\.isEnabled,toEqual:true,timeout:8))
        }
        let first = "Open Test Calendar"
        let second = "Open Test Notebook"
        send(first)
        app.buttons["New chat"].tap()
        XCTAssertTrue(app.staticTexts["Welcome, Anish!"].waitForExistence(timeout:4))
        send(second)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Welcome, Anish!"].waitForExistence(timeout:6))
        history.tap()
        let rows = app.buttons.matching(identifier:"chat.row")
        XCTAssertTrue(rows.element(boundBy:1).waitForExistence(timeout:5))
        XCTAssertTrue(rows.element(boundBy:0).label.contains(second))
        let shot = XCTAttachment(screenshot:app.screenshot())
        shot.name = "Chats"
        shot.lifetime = .keepAlways
        add(shot)
        let search = app.textFields["Search chats"]
        search.tap()
        search.typeText("Calendar")
        XCTAssertTrue(rows.element(boundBy:0).label.contains(first))
        rows.element(boundBy:0).tap()
        XCTAssertTrue(app.staticTexts[first].waitForExistence(timeout:5))
        XCTAssertFalse(app.staticTexts[second].exists)
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"chat.tools").firstMatch.exists)
        send("Open Test Mail")
        history.tap()
        XCTAssertTrue(rows.element(boundBy:0).waitForExistence(timeout:5))
        XCTAssertTrue(rows.element(boundBy:0).label.contains(first))
        app.buttons["Chat options"].firstMatch.tap()
        app.buttons["Delete chat"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(rows.element(boundBy:0).waitForExistence(timeout:5))
        XCTAssertTrue(rows.element(boundBy:0).label.contains(second))
        app.buttons["Close history"].tap()
        XCTAssertTrue(app.staticTexts["Welcome, Anish!"].waitForExistence(timeout:5))
    }

    @MainActor func testChatModelMenu() {
        let app = XCUIApplication()
        app.launch()
        let picker = app.buttons["live.model"]
        XCTAssertTrue(picker.waitForExistence(timeout:8))
        picker.tap()
        let sol = app.buttons["model.sol"]
        XCTAssertTrue(sol.waitForExistence(timeout:5))
        XCTAssertTrue(sol.label.contains("GPT-6.2 Sol"))
        let apple = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Apple Intelligence")).firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout:5))
        let qwen = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Qwen3-VL 4B")).firstMatch
        XCTAssertTrue(qwen.exists)
        let q35 = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Qwen3.5 4B")).firstMatch
        XCTAssertTrue(q35.exists)
        #if targetEnvironment(simulator)
        XCTAssertFalse(qwen.isEnabled)
        XCTAssertFalse(q35.isEnabled)
        #endif
        let image = XCTAttachment(screenshot:app.screenshot())
        image.name = "Chat model picker"
        image.lifetime = .keepAlways
        add(image)
        apple.tap()
        XCTAssertTrue(app.buttons["live.model"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["live.allowed"].exists)
    }
}

extension KeypadTests {
    @MainActor func testWelcomeComposer() {
        let app = XCUIApplication()
        app.launch()
        let entry = app.descendants(matching:.any).matching(identifier:"live.prompt").firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:6))
        entry.tap()
        entry.typeText("Open Maps")
        XCTAssertTrue(app.buttons["live.go"].isEnabled)
        let send = app.buttons["live.go"]
        XCTAssertGreaterThanOrEqual(send.frame.width,44)
        XCTAssertEqual(entry.frame.midY,send.frame.midY,accuracy:1)
        let shot = XCTAttachment(screenshot:app.screenshot())
        shot.name = "Composer"
        shot.lifetime = .keepAlways
        add(shot)
        entry.typeText(" and look for places along the waterfront near the park")
        XCTAssertGreaterThan(entry.frame.height,send.frame.height)
        XCTAssertLessThanOrEqual(entry.frame.maxY,send.frame.maxY + 1)
        XCTAssertFalse(app.staticTexts["live.status"].exists)
        app.buttons["Clear"].tap()
        XCTAssertFalse(app.buttons["live.go"].isEnabled)
        XCTAssertTrue(app.staticTexts["Welcome, Anish!"].exists)
    }
}

#if targetEnvironment(simulator)
extension KeypadTests {
    @MainActor func testTenMinuteTimerAuthorization() throws {
        try checkTimer(simulating:false)
    }

    @MainActor func testTenMinuteTimerWithSimulatedService() throws {
        try checkTimer(simulating:true)
    }

    @MainActor private func checkTimer(simulating:Bool) throws {
        let app = XCUIApplication()
        if simulating { app.launchArguments = ["--simulate-timer-service"] }
        // Exercise offline behavior without requiring a ChatGPT account.
        app.launchArguments += ["-ios-use.chatEngine.v2","apple"]
        app.launch()
        let input = app.descendants(matching:.any).matching(identifier:"live.prompt").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:6))
        input.tap()
        input.typeText("set a 10 minute timer")
        app.buttons["live.go"].tap()
        let springboard = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let prompt = springboard.alerts.firstMatch
        if !simulating && prompt.waitForExistence(timeout:3) {
            let title = prompt.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator:" ").lowercased()
            guard title.contains("ios-use"), title.contains("alarm") else {
                XCTFail("Unexpected simulator prompt: " + title); return
            }
            prompt.buttons["Allow"].tap()
        }
        let cancel = app.buttons["timer.cancel"]
        // iOS 27.3 simulators can return denied immediately on first use.
        // A denied request must never render an active timer or claim success.
        let denied = app.staticTexts["Allow Alarms for ios-use in Settings to start timers. No timer was started."]
        if !simulating && denied.exists {
            XCTAssertFalse(cancel.exists)
            XCTAssertFalse(app.staticTexts["Started a timer for 10 minutes."].exists)
            return
        }
        guard cancel.waitForExistence(timeout:8) else {
            XCTFail("No active timer: " + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator:" | "))
            return
        }
        XCTAssertTrue(app.staticTexts["Started a timer for 10 minutes."].exists)
        let shot = XCTAttachment(screenshot:app.screenshot())
        shot.name = "Timer"
        shot.lifetime = .keepAlways
        add(shot)
        cancel.tap()
        XCTAssertTrue(app.staticTexts["timer.inactive"].waitForExistence(timeout:5))
        XCTAssertFalse(cancel.exists)
    }
}
#endif
