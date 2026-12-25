import XCTest

final class BojiUITests: XCTestCase {
    @MainActor func testExpandedExerciseLibrary() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity"]
        app.launch(); defer { app.terminate() }
        func openLibrary() {
            let menu = app.buttons["trainingOptions"]; XCTAssertTrue(menu.waitForExistence(timeout: 10)); menu.tap()
            app.buttons["动作库"].tap()
            let search = app.searchFields.firstMatch
            if !search.isHittable { app.swipeDown() }
            XCTAssertTrue(search.waitForExistence(timeout: 8))
        }
        func capture(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        openLibrary()
        let cases = [("上斜俯卧撑","incline-push-up"),("胸托","chest-supported-dumbbell-row"),("单臂绳索","single-arm-cable-row"),("哑铃上拉","dumbbell-pullover"),("绳索反向","cable-reverse-fly"),("哑铃过头","overhead-dumbbell-extension"),("专注弯举","concentration-curl"),("坐姿提踵","seated-calf-raise"),("反向弓步","reverse-lunge"),("登阶","step-up"),("后踢腿","cable-glute-kickback"),("反向卷腹","reverse-crunch"),("帕洛夫","pallof-press"),("鸟狗","bird-dog")]
        for (query,id) in cases {
            replace(app.searchFields.firstMatch, with: query)
            XCTAssertTrue(app.buttons["exercise_" + id].waitForExistence(timeout: 6), id)
        }
        capture("Library 01 新动作可搜索与离线缩略图")
        app.buttons["exercise_bird-dog"].tap()
        let open = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "showWorkoutDemo_")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10)); reveal(open, in: app); open.tap()
        let demo = app.descendants(matching: .any).matching(identifier: "exerciseDemo_bird-dog").firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 8))
        let first = demo.screenshot().pngRepresentation
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNotEqual(first, demo.screenshot().pngRepresentation)
        let pause = app.buttons["toggleExerciseDemo"]; reveal(pause, in: app); pause.tap()
        let frozen = demo.screenshot().pngRepresentation
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(frozen, demo.screenshot().pngRepresentation)
        capture("Library 02 鸟狗式播放与暂停")
        app.buttons["saveWorkout"].tap()
        openLibrary(); replace(app.searchFields.firstMatch, with: "绳索面拉")
        app.buttons["exercise_face-pull"].tap()
        let face = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "showWorkoutDemo_")).firstMatch
        XCTAssertTrue(face.waitForExistence(timeout: 8)); reveal(face, in: app); face.tap()
        let faceDemo = app.descendants(matching: .any).matching(identifier: "exerciseDemo_face-pull").firstMatch
        XCTAssertTrue(faceDemo.waitForExistence(timeout: 8)); capture("Library 03 面拉重绘与肌群标识")
    }

    @MainActor func testPreferencesReviewAndNutritionDetail() throws {
        struct Config: Decodable { var baseURL: String, code: String }
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationPages", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowProfile", "-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) { let b = app.buttons[id].firstMatch; XCTAssertTrue(b.waitForExistence(timeout: 12), id); if !b.isHittable { reveal(b, in: app) }; b.tap() }
        func capture(_ title: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = title; a.lifetime = .keepAlways; add(a) }
        tap("editProfile")
        XCTAssertTrue(app.navigationBars["目标与偏好"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.textFields["每日热量"].exists)
        tap("tag_我的目标_增肌"); tap("tag_喜欢吃_米饭")
        tap("addTag_我的目标")
        replace(app.textFields["customTag_我的目标"], with: "改善灵活性")
        tap("添加")
        capture("Pages 01 目标 tags 与饮食偏好")
        let capacity = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "训练容量")).firstMatch
        reveal(capacity, in: app); capacity.tap()
        let field = app.textFields["preference_训练容量"]
        XCTAssertTrue(field.waitForExistence(timeout: 8)); replace(field, with: "每次16个工作组")
        tap("saveProfile")
        tap("editProfile")
        XCTAssertTrue(app.buttons["tag_我的目标_增肌"].isSelected)
        XCTAssertTrue(app.buttons["tag_喜欢吃_米饭"].isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        tap("设置"); tap("修改历史与撤销")
        let change = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "historyChange_")).firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 10)); change.tap()
        XCTAssertTrue(app.navigationBars["修改审阅"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["已保存"].exists)
        capture("Pages 02 修改审阅逐项对比")
        // Return out of focused review before navigating to another root tab.
        app.navigationBars.buttons.firstMatch.tap(); app.navigationBars.buttons.firstMatch.tap(); app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["饮食"].tap(); tap("nutritionPlans")
        tap("nutritionPlan_ui-plan")
        XCTAssertTrue(app.navigationBars["饮食计划"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["planCalories"].exists)
        XCTAssertFalse(app.textFields["nutritionPlanTitle"].exists)
        tap("planMeal_breakfast")
        XCTAssertTrue(app.staticTexts["80g"].waitForExistence(timeout: 8))
        // Snapshot after the explicit 0.22-second expansion finishes.
        Thread.sleep(forTimeInterval: 0.4)
        capture("Pages 03 饮食计划阅读与餐次展开")
        tap("editNutritionPlan")
        XCTAssertTrue(app.textFields["nutritionPlanTitle"].waitForExistence(timeout: 8))
        replace(app.textFields["nutritionPlanTitle"], with: "测试计划已编辑")
        tap("saveNutritionPlan")
        XCTAssertTrue(app.staticTexts["测试计划已编辑"].waitForExistence(timeout: 8))
        tap("scheduleNutritionPlan")
        XCTAssertTrue(app.staticTexts["已安排 1 餐，吃完后在饮食页确认。"].waitForExistence(timeout: 8))
        tap("scheduleNutritionPlan")
        XCTAssertTrue(app.staticTexts["今天已安排过，原记录保持不变。"].waitForExistence(timeout: 8))
        capture("Pages 04 安排与重复安排反馈")
    }

    @MainActor func testNutritionPlanAndDailyExecution() throws {
        struct Connection: Decodable { var baseURL: String, code: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableCloudMigration", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) { let b = app.buttons[id].firstMatch; XCTAssertTrue(b.waitForExistence(timeout: 12), id); if !b.isHittable { reveal(b, in: app) }; b.tap() }
        func capture(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        app.tabBars.buttons["饮食"].tap(); tap("nutritionPlans"); tap("newNutritionPlan")
        let title = app.textFields["nutritionPlanTitle"]; XCTAssertTrue(title.waitForExistence(timeout: 8)); replace(title, with: "每日饮食验收")
        replace(app.textFields["planFood_0_0"], with: "合成测试食物")
        app.buttons["营养（选填）"].tap()
        replace(app.textFields["nutrition热量"], with: "200")
        tap("saveNutritionPlan")
        let plan = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "nutritionPlan_")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 8)); plan.tap()
        tap("scheduleNutritionPlan")
        XCTAssertTrue(app.staticTexts["已安排 1 餐，吃完后在饮食页确认。"].waitForExistence(timeout: 8))
        tap("scheduleNutritionPlan")
        XCTAssertTrue(app.staticTexts["今天已安排过，原记录保持不变。"].waitForExistence(timeout: 8))
        capture("Diet 01 保存编辑和重复安排")
        app.navigationBars.buttons.element(boundBy: 0).tap(); app.navigationBars.buttons.element(boundBy: 0).tap()
        let eat = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "eatMeal_diet-")).firstMatch
        XCTAssertTrue(eat.waitForExistence(timeout: 8)); reveal(eat, in: app); eat.tap()
        let calories = app.staticTexts["dailyCalories"]; reveal(calories, in: app); XCTAssertEqual(calories.label, "200")
        XCTAssertFalse(app.descendants(matching: .any)["dailyCaloriesTarget"].firstMatch.exists)
        capture("Diet 02 确认已吃后计入摄入")
        app.terminate(); app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableCloudMigration"]; app.launch()
        app.tabBars.buttons["饮食"].tap(); tap("nutritionPlans")
        XCTAssertTrue(app.staticTexts["每日饮食验收"].waitForExistence(timeout: 10))
        capture("Diet 04 重启后保留计划")
    }

    @MainActor func testRoutineSetupFromAgentHome() throws {
        struct Config: Decodable { var baseURL: String, code: String }
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        let manage = app.buttons["agentTab_connect"]
        XCTAssertTrue(manage.waitForExistence(timeout: 15)); manage.tap()
        let entry = app.buttons["agentRoutineSetup"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        reveal(entry, in: app); XCTAssertTrue(entry.isHittable)
        let home = XCTAttachment(screenshot: app.screenshot()); home.name = "Routine 01 管理页简报入口"; home.lifetime = .keepAlways; add(home)
        entry.tap()
        let url = app.textFields["pushURL"].firstMatch
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["pushName"].value as? String, "Grok Bot")
        XCTAssertTrue(app.textFields["pushSecret"].exists)
        XCTAssertEqual(app.switches["pushKind_followup"].firstMatch.value as? String, "1")
        XCTAssertFalse(app.buttons["pushSave"].isEnabled)
        let form = XCTAttachment(screenshot: app.screenshot()); form.name = "Routine 02 Webhook 表单默认训练跟进"; form.lifetime = .keepAlways; add(form)
    }

    @MainActor func testAgentPairingReturnAndOverview() async throws {
        struct Connection: Decodable { var baseURL: String, code: String, validationURL: String, triggerToken: String, agentID: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch; XCTAssertTrue(button.waitForExistence(timeout: 12), id)
            if !button.isHittable { reveal(button, in: app) }; button.tap()
        }
        func capture(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        func claim(short: Bool = false) async throws -> [String: String] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL + (short ? "?short=1" : ""))))
            request.setValue(config.triggerToken, forHTTPHeaderField: "x-validation-token")
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        }
        tap("agentHomeAdd"); tap("Claude"); tap("agentLinkGenerate")
        XCTAssertTrue(app.buttons["agentInviteCopy"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        _ = try await claim()
        app.activate()
        let code = app.staticTexts["agentApprovalEmail"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10)); XCTAssertEqual(code.label, "pairing@example.test"); XCTAssertFalse(app.staticTexts["agentApprovalCode"].exists)
        XCTAssertFalse(app.buttons["agentInviteCopy"].exists)
        replace(app.textFields["agentApprovalName"], with: "我的饮食助手")
        app.swipeUp()
        capture("Agent 01 账户确认与连接时自定义名称")
        tap("agentApprovalAllow")
        XCTAssertTrue(code.waitForNonExistence(timeout: 10))
        tap("agentOverviewOpen")
        XCTAssertTrue(app.staticTexts["我的饮食助手"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.otherElements["agentOverviewTotals"].waitForExistence(timeout: 10))
        capture("Agent 02 完整统计与连接总览")
        tap("agentUsage_" + config.agentID)
        XCTAssertTrue(app.otherElements["agentUsageStats"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["45 次"].exists)
        capture("Agent 03 调用与修改分别统计")
        tap("agentEditProfile")
        let profileName = app.textFields["agentProfileName"]
        XCTAssertTrue(profileName.waitForExistence(timeout: 10))
        replace(profileName, with: "我的训练教练")
        tap("agentProfileSave")
        XCTAssertTrue(app.staticTexts["我的训练教练"].firstMatch.waitForExistence(timeout: 8))
        capture("Agent 06 自定义显示名称")
        app.navigationBars.buttons.element(boundBy: 0).tap(); app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("agentHomeAdd"); tap("Claude"); tap("agentLinkGenerate")
        XCTAssertTrue(app.buttons["agentInviteCopy"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home); let second = try await claim(); app.activate()
        XCTAssertTrue(code.waitForExistence(timeout: 10)); XCTAssertEqual(code.label, "pairing@example.test")
        tap("agentApprovalLater")
        XCTAssertTrue(code.waitForNonExistence(timeout: 8))
        tap("agentApprovalRow_" + (try XCTUnwrap(second["id"])))
        XCTAssertTrue(code.waitForExistence(timeout: 5)); tap("agentApprovalDeny")
        XCTAssertTrue(code.waitForNonExistence(timeout: 8))
        capture("Agent 04 稍后处理与拒绝")
        tap("agentHomeAdd"); tap("Claude"); tap("agentLinkGenerate")
        XCTAssertTrue(app.buttons["agentInviteCopy"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home); _ = try await claim(short: true); app.activate()
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["agentApprovalExpired"].waitForExistence(timeout: 25))
        XCTAssertFalse(code.exists)
        XCTAssertTrue(app.buttons["agentInviteCopy"].exists)
        capture("Agent 05 过期提示与重新连接")
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowAgent", "-bojiDisableCloudMigration"]
        app.launch(); tap("agentOverviewOpen"); tap("agentUsage_" + config.agentID); tap("agentEditProfile")
        XCTAssertTrue(profileName.waitForExistence(timeout: 10))
        XCTAssertEqual(profileName.value as? String, "我的训练教练")
        XCTAssertTrue(app.staticTexts["Muse"].exists)
        capture("Agent 07 重启后保留名称及原始来源")
    }

    @MainActor func testEmailAccountBinding() async throws {
        struct Connection: Decodable { var baseURL: String, code: String, validationURL: String, triggerToken: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationEmailAccount", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func capture(_ title: String) { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = title; shot.lifetime = .keepAlways; add(shot) }
        func control() async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL)))
            request.setValue(config.triggerToken, forHTTPHeaderField: "x-validation-token")
            let (data, _) = try await URLSession.shared.data(for: request)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let login = app.buttons["personalAgentPrepare"]
        XCTAssertTrue(login.waitForExistence(timeout: 15)); XCTAssertFalse(app.buttons["agentHomeAdd"].exists)
        capture("登录01 未绑定邮箱不能使用 Agent"); login.tap()
        let email = app.textFields["accountEmail"]
        XCTAssertTrue(email.waitForExistence(timeout: 8)); XCTAssertFalse(app.textFields["accountCode"].exists); XCTAssertFalse(app.textFields["accountName"].exists)
        replace(email, with: "ui@example.test")
        let humanCheck = app.buttons["accountHumanCheck"]
        XCTAssertTrue(humanCheck.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["accountSendCode"].isEnabled)
        humanCheck.tap()
        let sendCode = app.buttons["accountSendCode"]
        XCTAssertTrue(NSPredicate(format: "isEnabled == true").evaluate(with: sendCode) || {
            let exp = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: sendCode)
            return XCTWaiter.wait(for: [exp], timeout: 10) == .completed
        }())
        capture("登录02 独立邮箱页与人机验证通过")
        sendCode.tap()
        let code = app.textFields["accountCode"]; XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["accountEmail"].exists); XCTAssertTrue(app.navigationBars["输入验证码"].exists)
        let result = try await control(), correct = try XCTUnwrap(result["code"] as? String)
        let wrong = correct == "000000" ? "111111" : "000000"
        replace(code, with: String(wrong.prefix(5)))
        let before = try await control(); XCTAssertEqual(before["verifyRequests"] as? Int, 0)
        capture("登录03 五位验证码不提交"); code.typeText(String(wrong.suffix(1)))
        XCTAssertTrue(app.buttons["accountVerify"].waitForExistence(timeout: 10))
        let failed = try await control(); XCTAssertEqual(failed["verifyRequests"] as? Int, 1)
        capture("登录04 错误验证码可更正")
        replace(code, with: correct)
        XCTAssertTrue(app.staticTexts["已登录"].waitForExistence(timeout: 8) || app.buttons["agentHomeAdd"].waitForExistence(timeout: 8))
        app.tabBars.buttons["我的"].tap()
        let settings = app.buttons["profileAccountSettings"].firstMatch; reveal(settings, in: app); settings.tap()
        XCTAssertTrue(app.staticTexts["已登录"].waitForExistence(timeout: 8))
        let success = try await control(); XCTAssertEqual(success["verifyRequests"] as? Int, 2)
        let name = app.textFields["accountName"]; XCTAssertTrue(name.waitForExistence(timeout: 5)); replace(name, with: "账户验收")
        let save = app.buttons["accountSave"]; reveal(save, in: app); save.tap()
        XCTAssertTrue(app.buttons["已保存"].waitForExistence(timeout: 8)); capture("登录05 六位自动提交并保留资料")
        app.tabBars.buttons["Personal Agent"].tap()
        if app.navigationBars["账户设置"].exists { app.navigationBars["账户设置"].buttons.firstMatch.tap() }
        XCTAssertTrue(app.buttons["agentHomeAdd"].waitForExistence(timeout: 10))
        app.terminate(); app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowProfile", "-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity"]; app.launch()
        XCTAssertTrue(app.staticTexts["账户验收"].firstMatch.waitForExistence(timeout: 10))
        let account = app.buttons["profileAccountSettings"].firstMatch; reveal(account, in: app); account.tap()
        XCTAssertTrue(app.staticTexts["ui@example.test"].waitForExistence(timeout: 10)); capture("登录06 重启后保持登录")
        let logout = app.buttons["accountLogout"]; reveal(logout, in: app); logout.tap()
        XCTAssertTrue(app.buttons["确认退出"].waitForExistence(timeout: 5)); app.buttons["确认退出"].tap()
        XCTAssertTrue(app.textFields["accountEmail"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Personal Agent"].tap(); XCTAssertTrue(app.buttons["personalAgentPrepare"].waitForExistence(timeout: 8)); XCTAssertFalse(app.buttons["agentHomeAdd"].exists)
        app.terminate(); app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity"]; app.launch()
        XCTAssertTrue(app.buttons["personalAgentPrepare"].waitForExistence(timeout: 10)); XCTAssertFalse(app.buttons["agentHomeAdd"].exists)
        capture("登录07 退出与重启后 Agent 均要求登录")
    }

    @MainActor func testPersonalAgentUnifiedEntry() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiShowAgent"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.buttons["personalAgentPrepare"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["使用波吉托管"].exists)
        XCTAssertFalse(app.staticTexts["连接自己的 Mac"].exists)
        XCTAssertFalse(app.buttons["connectMacManual"].exists)
        XCTAssertFalse(app.buttons["agentLinkCreate"].exists)
        app.buttons["personalAgentPrepare"].tap()
        XCTAssertTrue(app.textFields["accountEmail"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["邮箱登录"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Personal Agent 统一入口与未初始化状态"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testTrainingCalendarMonthAndFilter() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity"]
        app.launch(); defer { app.terminate() }
        let kernel = Calendar.current
        let today = kernel.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(kernel.date(byAdding: .day, value: -1, to: today))
        let empty = try XCTUnwrap(kernel.date(byAdding: .day, value: -2, to: today))
        func identifier(_ prefix: String, _ date: Date) -> String {
            let d = kernel.dateComponents([.year, .month, .day], from: date)
            return prefix + String(format: "_%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
        }
        let monthEntry = app.buttons["openFullCalendar"].firstMatch
        let filter = app.buttons["toggleOnlyTrainingDays"].firstMatch
        let showDay = app.buttons["calendarShowDayOnHome"]
        func openMonth(containing day: Date) {
            XCTAssertTrue(monthEntry.waitForExistence(timeout: 8))
            monthEntry.tap()
            XCTAssertTrue(filter.waitForExistence(timeout: 5))
            if filter.value as? String == "已开启" { filter.tap() }
            if !kernel.isDate(today, equalTo: day, toGranularity: .month) {
                app.buttons["上一个月"].tap()
            }
        }

        openMonth(containing: today)
        XCTAssertTrue(app.buttons[identifier("trainingMonthDate", today)].isSelected)
        app.buttons["关闭"].firstMatch.tap()
        openMonth(containing: empty)
        app.buttons[identifier("trainingMonthDate", empty)].tap()
        reveal(showDay, in: app); showDay.tap()
        XCTAssertTrue(app.descendants(matching: .any)["calendarEmptyDay"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["calendarBackToToday"].tap()

        openMonth(containing: yesterday)
        let previous = app.buttons[identifier("trainingMonthDate", yesterday)]
        XCTAssertTrue(previous.label.contains("热力 1 档"))
        previous.tap()
        reveal(showDay, in: app); showDay.tap()
        app.buttons["reviewCalendarWorkout"].tap()
        XCTAssertTrue(app.staticTexts["workoutReviewTitle"].waitForExistence(timeout: 5))
        leaveWorkoutReview(in: app)
        app.buttons["calendarBackToToday"].tap()

        openMonth(containing: yesterday)
        filter.tap()
        XCTAssertTrue(app.descendants(matching: .any)["trainingCalendarMonthList"].firstMatch.exists)
        XCTAssertTrue(app.buttons["calendarReview_validation-last-push"].firstMatch.exists)
        XCTAssertFalse(app.buttons[identifier("trainingMonthDate", empty)].exists)
        app.buttons["关闭"].firstMatch.tap()
        monthEntry.tap()
        XCTAssertEqual(filter.value as? String, "已开启")
        filter.tap()
    }

    @MainActor func testPlanAccordionAndProfileSummary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiDisableCloudMigration", "-bojiDisableSyncPolling",
                               "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let legs = app.buttons["trainingDay_legs"]
        XCTAssertTrue(legs.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertGreaterThanOrEqual(legs.frame.width, 44)
        XCTAssertGreaterThanOrEqual(legs.frame.height, 44)
        let collapsedWidth = legs.frame.width
        legs.tap()
        XCTAssertTrue(legs.isSelected)
        XCTAssertGreaterThan(legs.frame.width, collapsedWidth)
        XCTAssertEqual(app.staticTexts["trainingPlanTitle"].label, "腿日")
        let exercise = app.buttons["openPlanExercise1"]
        reveal(exercise, in: app); exercise.tap()
        for id in ["recordPlanExercise1", "replacePlanExercise1", "historyPlanExercise1"] {
            let action = app.buttons[id]
            XCTAssertTrue(action.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(action.frame.height, 44)
        }
        captureEditorial("I3–I4 计划手风琴与动作托盘", in: app)

        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 5))
        let compact = app.buttons["profileCompactSummary"]
        // The header shows the full profile until the user scrolls past it.
        app.swipeUp()
        XCTAssertTrue(compact.waitForExistence(timeout: 5))
        XCTAssertTrue(compact.isHittable)
        XCTAssertGreaterThanOrEqual(compact.frame.height, 44)
        app.swipeUp()
        XCTAssertTrue(compact.isHittable, "浏览下方内容时概览入口应保持吸顶。")
        compact.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let close = app.buttons["profileSummaryClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["editProfile"].isHittable)
        XCTAssertTrue(app.buttons["openTrainingReport"].exists)
        captureEditorial("I5 个人概览浮层", in: app)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    @MainActor func testDietProgressWithoutTargets() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        app.tabBars.buttons["饮食"].tap()
        XCTAssertTrue(app.staticTexts["dailyCalories"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["dailyCaloriesTarget"].firstMatch.exists)
        for title in ["蛋白质", "碳水", "脂肪"] {
            let nutrient = app.descendants(matching: .any)["dailyNutrient_" + title].firstMatch
            XCTAssertTrue(nutrient.exists)
            XCTAssertTrue(nutrient.label.contains("目标未设置"))
        }
    }

    @MainActor func testProfileActivityGridSelection() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiShowProfile", "-bojiDisableSyncPolling", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let grid = app.descendants(matching: .any)["profileActivityGrid"].firstMatch
        let detail = app.staticTexts["profileSelectedDay"]
        reveal(grid, in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 4))
        // Middle of the Thursday cell ten weeks ago, away from the gaps and future dates.
        let step = (grid.frame.width - 28 - 15 + 3) / 20
        let offset = CGVector(dx: 14 + 15 + 9.5 * step - 1.5,
                              dy: detail.frame.minY - grid.frame.minY - 8 - 3.5 * step)
        grid.coordinate(withNormalizedOffset: .zero).withOffset(offset).tap()
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let monday = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: Date())?.start)
        let thursday = try XCTUnwrap(calendar.date(byAdding: .day, value: -67, to: monday))
        XCTAssertTrue(detail.label.hasPrefix(thursday.formatted(.dateTime.month().day())), detail.label)
        captureEditorial("个人活动日历日期选择", in: app)
        reveal(app.buttons["openPersonalRecords"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["weeklyVolumeCard"].firstMatch.exists)
    }

    @MainActor func testProfilePullDownSummary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 5))
        let content = app.scrollViews.firstMatch
        let top = content.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.26))
        let bottom = content.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.7))
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.1)
        let close = app.buttons["profileSummaryClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        app.swipeUp()
        let compact = app.buttons["profileCompactSummary"]
        XCTAssertTrue(compact.waitForExistence(timeout: 5))
        XCTAssertTrue(compact.isHittable)
        compact.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    #if targetEnvironment(simulator)
    // Run on a fresh simulator. Each flow also verifies persistence across a real process restart.
    @MainActor func testWelcomeOfflineBasics() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiWelcomeTest"]
        app.launch(); defer { app.terminate() }
        func tap(_ key: String) {
            let b = app.buttons[key].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout: 5), key)
            if !b.isHittable { reveal(b, in: app) }
            b.tap()
        }
        tap("basicGoal_增肌"); tap("basicGoal_提高力量")
        captureEditorial("引导1目标", in: app)
        tap("basicContinue")
        tap("公斤 kg"); tap("厘米 cm")
        replace(app.textFields["basicHeight"], with: "180"); tap("完成输入")
        replace(app.textFields["basicWeight"], with: "80"); tap("完成输入")
        tap("磅 lb")
        XCTAssertEqual(app.textFields["basicWeight"].value as? String, "176.37")
        tap("英尺 ft / in")
        XCTAssertEqual(app.textFields["basicFeet"].value as? String, "5")
        tap("厘米 cm")
        XCTAssertEqual(app.textFields["basicHeight"].value as? String, "180")
        captureEditorial("引导2单位", in: app)
        tap("basicContinue"); tap("女")
        captureEditorial("引导3关于你", in: app)
        tap("welcomeBack"); tap("basicContinue"); tap("basicContinue")
        XCTAssertTrue(app.tabBars.buttons["训练"].waitForExistence(timeout: 6))
        app.terminate(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 6))
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["bodyLatest"].firstMatch.waitForExistence(timeout: 6))
        tap("profileBasics")
        XCTAssertTrue(app.buttons["basicGoal_增肌"].isSelected)
        XCTAssertTrue(app.buttons["basicGoal_提高力量"].isSelected)
        XCTAssertTrue(app.buttons["磅 lb"].isSelected)
        tap("basicContinue")
    }

    @MainActor func testWelcomeSkip() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiWelcomeTest"]
        app.launch(); defer { app.terminate() }
        let skip = app.buttons["welcomeSkip"]
        XCTAssertEqual(skip.label, "跳过当前步骤")
        app.buttons["basicGoal_增肌"].tap()
        skip.tap()
        XCTAssertTrue(app.textFields["basicHeight"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["welcomeTitle"].label, "关于你")
        app.buttons["welcomeBack"].tap()
        XCTAssertFalse(app.buttons["basicGoal_增肌"].isSelected)
        app.buttons["basicGoal_减脂"].tap()
        app.buttons["basicContinue"].tap()
        replace(app.textFields["basicWeight"], with: "80")
        app.buttons["完成输入"].tap()
        skip.tap()
        XCTAssertTrue(app.buttons["basicBirthday"].waitForExistence(timeout: 5))
        app.buttons["女"].tap()
        skip.tap()
        XCTAssertTrue(app.tabBars.buttons["训练"].waitForExistence(timeout: 6))
        app.terminate(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 6))
        app.tabBars.buttons["我的"].tap()
        XCTAssertFalse(app.descendants(matching: .any)["bodyLatest"].firstMatch.exists)
        app.buttons["profileBasics"].tap()
        XCTAssertTrue(app.buttons["basicGoal_减脂"].isSelected)
        app.swipeUp()
        XCTAssertFalse(app.buttons["女"].isSelected)
    }
    #endif

    @MainActor func testWorkoutNumberScrub() throws {
        let app = XCUIApplication()
        openFreeWorkoutFixture(app)
        defer { app.terminate() }
        app.buttons["quickEditSet1"].tap()
        let hint = app.staticTexts["setNumberHint1"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        reveal(hint, in: app)
        XCTAssertTrue(hint.isHittable)
        let weight = app.textFields["重量"], reps = app.textFields["次数"]
        func drag(_ field: XCUIElement, by dy: CGFloat) {
            let origin = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: dy)),
                         withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        // Accessibility derives dimensions by subtracting fractional screen coordinates.
        // Allow only floating point error (e.g. 43.99999999999994), well below one pixel.
        for id in ["重量Plus", "重量Minus", "次数Plus", "次数Minus"] {
            let rect = app.buttons[id].frame
            XCTAssertGreaterThanOrEqual(min(rect.width, rect.height), 44 - 0.000001, id)
        }
        if app.frame.width < 382 {
            XCTAssertLessThan(weight.frame.maxY, reps.frame.minY)
        } else {
            XCTAssertLessThan(weight.frame.maxX, reps.frame.minX)
        }
        let originalReps = reps.value as? String
        let y = weight.frame.midY
        drag(weight, by: -86)
        let adjusted = try XCTUnwrap(Double(weight.value as? String ?? ""))
        XCTAssertGreaterThan(adjusted, 0)
        XCTAssertEqual(weight.frame.midY, y, accuracy: 3)
        XCTAssertEqual(reps.value as? String, originalReps)
        captureEditorial("数字滑动提示", in: app)
        drag(weight, by: 48)
        XCTAssertLessThan(try XCTUnwrap(Double(weight.value as? String ?? "")), adjusted)
        let before = try XCTUnwrap(Int(reps.value as? String ?? ""))
        drag(reps, by: -60)
        XCTAssertGreaterThan(try XCTUnwrap(Int(reps.value as? String ?? "")), before)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        reps.tap()
        XCTAssertTrue(app.buttons["完成输入"].waitForExistence(timeout: 4))
        app.buttons["完成输入"].tap()
    }

    @MainActor func testWorkoutSetStandbyStartAndRest() throws {
        let app = XCUIApplication()
        openFreeWorkoutFixture(app)
        defer { app.terminate() }
        let first = app.buttons["startSet1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["待开始"].exists)
        XCTAssertFalse(app.textFields["重量"].exists)
        XCTAssertFalse(app.textFields["次数"].exists)
        XCTAssertFalse(exertionDial(1, in: app).exists)
        XCTAssertFalse(app.buttons["completeSet1"].exists)
        XCTAssertGreaterThanOrEqual(app.buttons["quickEditSet1"].frame.height, 44)
        captureEditorial("U1 本组待开始", in: app)
        reveal(first, in: app); first.tap()
        let weight = app.textFields["重量"], reps = app.textFields["次数"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        XCTAssertTrue(reps.exists); XCTAssertLessThan(weight.frame.minX, reps.frame.minX)
        XCTAssertTrue(exertionDial(1, in: app).exists)
        let timer = app.buttons["activeSetTimer1"]
        XCTAssertTrue(timer.exists)
        reveal(timer, in: app); timer.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5)); XCTAssertFalse(weight.exists)
        reveal(first, in: app); first.tap()
        let complete = app.buttons["completeSet1"]
        reveal(complete, in: app); complete.tap()
        let tray = app.descendants(matching: .any)["restTray"].firstMatch
        XCTAssertTrue(tray.waitForExistence(timeout: 5))
        let next = app.buttons["startSet2"]
        XCTAssertTrue(app.buttons["quickEditSet2"].waitForExistence(timeout: 5))
        XCTAssertFalse(next.exists)
        XCTAssertFalse(app.buttons["completeSet2"].exists)
        XCTAssertTrue(app.staticTexts["沿用上一组"].exists)
        let skip = app.buttons["restSkip"]
        XCTAssertTrue(skip.isHittable)
        XCTAssertLessThan(skip.frame.maxY, app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'addTrainingSet_'")).firstMatch.frame.minY)
        captureEditorial("休息与下一组合并", in: app)
        skip.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 4))
        captureEditorial("跳过后开始下一组", in: app)
        reveal(next, in: app); next.tap()
        XCTAssertTrue(tray.waitForNonExistence(timeout: 5))
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        XCTAssertTrue(exertionDial(2, in: app).exists)
        XCTAssertTrue(app.buttons["completeSet2"].exists)
    }

    @MainActor func testWorkoutSessionPauseExitResumeRestartAndDiscard() async throws {
        let app = XCUIApplication()
        openFreeWorkoutFixture(app)
        defer { app.terminate() }
        let first = app.buttons["startSet1"]
        reveal(first, in: app); first.tap()
        let done = app.buttons["completeSet1"]; reveal(done, in: app); done.tap()
        XCTAssertTrue(app.buttons["restSkip"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["startSet2"].exists)
        let pause = app.buttons["toggleWorkoutPause"], elapsed = app.staticTexts["workoutElapsed"]
        reveal(pause, in: app); pause.tap()
        XCTAssertTrue(app.staticTexts["workoutSessionState"].label.contains("已暂停"))
        XCTAssertFalse(app.buttons["restChip"].exists)
        let frozen = elapsed.label
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(elapsed.label, frozen)
        captureEditorial("U4 已暂停与冻结总计时", in: app)
        app.buttons["pauseAndExitWorkout"].tap()
        let resume = app.buttons["resumeFreeWorkout"]
        XCTAssertTrue(resume.waitForExistence(timeout: 6))
        app.terminate(); app.launch()
        XCTAssertTrue(resume.waitForExistence(timeout: 6)); resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["workoutSessionState"].label.contains("已暂停"))
        XCTAssertEqual(elapsed.label, frozen)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setHeader_' AND label CONTAINS '已完成'")).firstMatch.exists)
        let second = app.buttons["startSet2"]; reveal(second, in: app); second.tap()
        XCTAssertTrue(app.staticTexts["workoutSessionState"].label.contains("训练中"))
        try await Task.sleep(for: .seconds(2))
        XCTAssertNotEqual(elapsed.label, frozen)
        reveal(pause, in: app); pause.tap()
        XCTAssertTrue(app.staticTexts["workoutSessionState"].label.contains("已暂停"))
        pause.tap()
        XCTAssertTrue(app.staticTexts["workoutSessionState"].label.contains("训练中"))

        app.buttons["workoutOptions"].tap()
        app.buttons["restartWorkout"].tap()
        let restartAlert = app.alerts["重新开始本次训练？"].firstMatch
        XCTAssertTrue(restartAlert.waitForExistence(timeout: 5))
        XCTAssertTrue(restartAlert.staticTexts.containing(NSPredicate(format: "label CONTAINS '1 组'")).firstMatch.exists)
        restartAlert.buttons["confirmRestartWorkout"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertFalse(elapsed.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setHeader_' AND label CONTAINS '已完成'")).firstMatch.exists)
        XCTAssertFalse(app.textFields["重量"].exists)
        app.buttons["workoutOptions"].tap(); app.buttons["discardWorkout"].tap()
        let discard = app.alerts["放弃本次训练？"].firstMatch.buttons["confirmDiscardWorkout"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5)); discard.tap()
        XCTAssertTrue(app.buttons["trainingOptions"].waitForExistence(timeout: 5))
        XCTAssertFalse(resume.exists)
    }

    @MainActor private func openFreeWorkoutFixture(_ app: XCUIApplication, guide: Bool = false) {
        app.launchArguments = ["-bojiDisableCloudMigration", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity",
                               "-bojiHealthKitEnabled", "NO", "-bojiRestAlerts", "NO"]
        app.launchArguments += guide ? ["-bojiResetSetReplyGuide"] : ["-bojiSetReplyGuideSeen", "YES"]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        let menu = app.buttons["trainingOptions"]
        let freeWorkout = app.buttons["自由训练"].firstMatch
        let add = app.buttons["addExercise"]
        menu.tap()
        XCTAssertTrue(freeWorkout.waitForExistence(timeout: 5))
        freeWorkout.tap()
        if !add.waitForExistence(timeout: 5) && menu.isHittable {
            menu.tap()
            XCTAssertTrue(freeWorkout.waitForExistence(timeout: 5))
            freeWorkout.tap()
        }
        XCTAssertTrue(add.waitForExistence(timeout: 8), "自由训练应打开带有添加动作入口的编辑页。")
        reveal(add, in: app); add.tap()
        app.buttons["bodyPart_legs"].tap()
        let exercise = app.buttons["exercise_leg-press"]; reveal(exercise, in: app); exercise.tap()
    }

    #if targetEnvironment(simulator)
    @MainActor func testGrokInvitation() throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["BOJI_GROK_TEST_URL"], url.hasPrefix("http://127.0.0.1:"),
              let session = env["BOJI_GROK_TEST_SESSION"] else { throw XCTSkip("Requires isolated review fixture") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", url,
            "-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launchEnvironment["BOJI_TEST_SESSION"] = session
        app.launch()
        defer { app.terminate() }
        func tap(_ id: String) {
            let e = app.buttons[id].firstMatch
            XCTAssertTrue(e.waitForExistence(timeout: 12), id)
            if !e.isHittable { reveal(e, in: app) }
            e.tap()
        }
        tap("agentHomeAdd")
        tap("Grok Bot")
        tap("agentInviteNext")
        tap("grokInviteCreate")
        XCTAssertTrue(app.buttons["grokOpenInvite"].waitForExistence(timeout: 10))
        let matching = app.staticTexts["grokApprovalCode"].firstMatch
        XCTAssertTrue(matching.waitForExistence(timeout: 90))
        XCTAssertTrue(matching.label.range(of: #"^\d{2}$"#, options: .regularExpression) != nil)
        captureEditorial("Grok 01 核对数字", in: app)
        tap("agentApprovalAllow")
        XCTAssertTrue(matching.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["agentInviteCopy"].exists)
    }

    @MainActor func testWorkoutHelpWithoutAgent() {
        let app = XCUIApplication()
        openFreeWorkoutFixture(app)
        defer { app.terminate() }
        let start = app.buttons["startSet1"]
        reveal(start, in: app)
        start.tap()
        XCTAssertTrue(app.buttons["completeSet1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["workoutHelp_equipment"].exists)
        app.buttons["askDuringWorkout"].tap()
        let muse = app.buttons["agentOpen_muse"]
        XCTAssertTrue(muse.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["agentOpen_grok"].exists)
        XCTAssertTrue(app.buttons["agentOpen_chatgpt"].exists)
        XCTAssertFalse(app.buttons["copyWorkoutHelp"].exists)
        XCTAssertFalse(app.buttons["sendWorkoutHelp"].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        captureEditorial("11 直接打开外部 Agent", in: app)
        if ProcessInfo.processInfo.environment["BOJI_TEST_OPEN_MUSE"] == "1" {
            muse.tap()
            let browser = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
            XCTAssertTrue(browser.wait(for: .runningForeground, timeout: 15))
            app.activate()
            XCTAssertTrue(muse.waitForExistence(timeout: 6))
        }
        app.buttons["cancelWorkoutHelp"].tap()
        XCTAssertTrue(muse.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["completeSet1"].exists)
        XCTAssertFalse(app.buttons["workoutHelpStatus_queued"].exists)
    }

    // Opt-in. Only the isolated loopback harness starts an actual worker.
    @MainActor func testWorkoutReplyDelivery() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["BOJI_DELIVERY_URL"], url.hasPrefix("http://127.0.0.1:"),
              let session = env["BOJI_DELIVERY_SESSION"] else { throw XCTSkip("Requires local delivery fixture") }
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", url,
                               "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO",
                               "-bojiRestAlerts", "NO", "-bojiSetReplyGuideSeen", "YES"]
        app.launchEnvironment["BOJI_TEST_SESSION"] = session
        continueAfterFailure = false
        app.launch()
        defer { app.terminate() }
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func tap(_ id: String) throws {
            let control = element(id)
            guard control.waitForExistence(timeout: 12), control.isEnabled else {
                captureEditorial("Missing " + id, in: app)
                throw NSError(domain: "DeliveryMissingControl_" + id, code: 1)
            }
            if !control.isHittable { reveal(control, in: app) }
            control.tap()
        }
        let workoutID = env["BOJI_DELIVERY_WORKOUT_ID"] ?? "once"
        try tap("startScheduledWorkout_" + workoutID)
        confirmPlannedStart(in: app)
        XCTAssertTrue(element("workoutElapsed").waitForExistence(timeout: 8))
        openSetForEntry(1, in: app)
        try tap("completeSet1")
        XCTAssertTrue(element("restSkip").waitForExistence(timeout: 6))
        try tap("askDuringWorkout")
        try tap("workoutHelp_weight")
        try tap("workoutHelpOption0")
        captureEditorial("01 Request", in: app)
        print("DELIVERY send", Date().timeIntervalSince1970)
        try tap("sendWorkoutHelp")
        XCTAssertTrue(element("sendWorkoutHelp").waitForNonExistence(timeout: 6))
        let statuses = ["awaiting_approval", "failed", "needs_input", "completed", "expired"]
        let predicate = NSPredicate(format: "identifier IN %@", statuses.map { "workoutHelpStatus_" + $0 })
        let answer = app.descendants(matching: .any).matching(predicate).firstMatch
        let arrived = answer.waitForExistence(timeout: 110)
        print("DELIVERY observed", Date().timeIntervalSince1970, arrived ? answer.identifier : "timeout")
        captureEditorial("02 Training", in: app)
        XCTAssertTrue(arrived)
        XCTAssertEqual(answer.identifier, "workoutHelpStatus_awaiting_approval")
        try tap("workoutHelpStatus_awaiting_approval")
        XCTAssertTrue(element("agentAdjustmentReason").waitForExistence(timeout: 8))
        captureEditorial("03 Proposal", in: app)
        try tap("collaborationAccept")
        XCTAssertTrue(element("undoAgentReply").waitForExistence(timeout: 12))
        print("DELIVERY accepted", Date().timeIntervalSince1970)
        captureEditorial("04 Accepted", in: app)
    }

    @MainActor func testWorkoutHelp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["BOJI_TEST_URL"], url.hasPrefix("http://127.0.0.1:"),
              let session = env["BOJI_TEST_SESSION"] else { throw XCTSkip("Run validate-agent-handoff.ts --workout-help") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", url,
            "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity",
            "-bojiHealthKitEnabled", "NO", "-bojiRestAlerts", "NO"]
        app.launchEnvironment["BOJI_TEST_SESSION"] = session
        app.launch()
        defer { app.terminate() }
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func tap(_ id: String) {
            let control = element(id)
            XCTAssertTrue(control.waitForExistence(timeout: 15), id)
            if !control.isHittable { reveal(control, in: app) }
            control.tap()
        }
        func complete(_ number: Int) {
            openSetForEntry(number, in: app)
            tap("completeSet\(number)")
        }
        tap("startScheduledWorkout_once")
        confirmPlannedStart(in: app)
        XCTAssertTrue(element("workoutElapsed").waitForExistence(timeout: 8))
        complete(1)
        XCTAssertTrue(element("restSkip").waitForExistence(timeout: 6))
        XCTAssertFalse(element("workoutHelp_equipment").exists)
        tap("toggleWorkoutPause")
        let frozen = element("workoutElapsed").label
        XCTAssertFalse(element("workoutHelp_equipment").exists)
        captureEditorial("00 暂停不弹出求助", in: app)
        tap("askDuringWorkout")
        for key in ["equipment","technique","weight","custom"] {
            XCTAssertTrue(element("workoutHelp_" + key).waitForExistence(timeout: 5), key)
        }
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        captureEditorial("01 主动求助", in: app)
        for (key, expected) in [("equipment", "替代动作"), ("technique", "准备姿势")] {
            tap("workoutHelp_" + key)
            let field = element("workoutHelpPrompt")
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertTrue((field.value as? String)?.contains(expected) == true)
            tap("workoutHelpOption1")
            XCTAssertTrue((field.value as? String)?.contains(key == "equipment" ? "哑铃" : "发力") == true)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            if key == "equipment" {
                captureEditorial("07 器械被占时选择哑铃", in: app)
                tap("changeWorkoutHelp")
                tap("workoutHelp_equipment")
                XCTAssertTrue((field.value as? String)?.contains("哑铃") == true)
            } else {
                XCTAssertTrue(element("collaborationMode").label.contains("只给建议"))
                captureEditorial("09 动作怎么做", in: app)
                for (name, status) in [("Mac A", "Mac 在线 · 自动接手"), ("Mac B", "Mac 在线 · Codex 未登录"), ("Mac C", "Mac 尚未上线")] {
                    tap("collaborationRecipient")
                    app.buttons[name].firstMatch.tap()
                    let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", status),
                                                             object: element("collaborationRecipient"))
                    await fulfillment(of: [matches], timeout: 8)
                }
            }
            tap("cancelWorkoutHelp")
            XCTAssertTrue(field.waitForNonExistence(timeout: 4))
            XCTAssertFalse(element("workoutHelp_equipment").exists)
            if key == "equipment" {
                tap("askDuringWorkout")
            } else {
                // Current focus is s1. Ask about the already completed s0 instead.
                let logged = element("setHeader_s0")
                reveal(logged, in: app)
                logged.swipeRight()
                let reference = element("quotedTrainingSet")
                XCTAssertTrue(reference.waitForExistence(timeout: 5))
                XCTAssertTrue(reference.label.contains("第 1 组") && reference.label.contains("60 kg"), reference.label)
                captureEditorial("12 右滑第 1 组求助", in: app)
            }
        }
        tap("workoutHelp_weight")
        XCTAssertTrue(element("sendWorkoutHelp").waitForExistence(timeout: 6))
        XCTAssertFalse(element("sendWorkoutHelp").isEnabled)
        tap("workoutHelpOption0")
        XCTAssertTrue(element("sendWorkoutHelp").isEnabled)
        captureEditorial("02 只调整本次训练", in: app)
        tap("sendWorkoutHelp")
        XCTAssertTrue(element("workoutHelpStatus_queued").waitForExistence(timeout: 16))
        XCTAssertEqual(element("workoutElapsed").label, frozen)
        captureEditorial("03 等待接手", in: app)
        tap("workoutHelpPickup")
        XCTAssertTrue(element("workoutHelpPickup").label.contains("已复制"))
        XCTAssertTrue(element("workoutHelpStatus_queued").exists)
        _ = try await URLSession.shared.data(from: URL(string: url + "/health?fixture=pickup")!)
        XCTAssertTrue(element("workoutHelpStatus_running").waitForExistence(timeout: 16))
        tap("toggleWorkoutPause")
        XCTAssertFalse(element("workoutHelp_equipment").exists)
        complete(2)
        XCTAssertTrue(element("workoutHelpStatus_awaiting_approval").waitForExistence(timeout: 18))
        let proposal = element("workoutHelpStatus_awaiting_approval")
        let showsWeight = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '剩余 2 组' AND label CONTAINS '60 → 55 kg'"), object: proposal)
        await fulfillment(of: [showsWeight], timeout: 8)
        XCTAssertTrue(element("finishWorkout").isHittable)
        XCTAssertTrue(element("workoutHelpStatus_awaiting_approval").wait(for: \.isHittable, toEqual: true, timeout: 6))
        captureEditorial("04 继续记录后收到提案", in: app)
        tap("workoutHelpStatus_awaiting_approval")
        XCTAssertTrue(element("agentAdjustmentReason").waitForExistence(timeout: 6))
        captureEditorial("13 训练中半屏提案", in: app)
        tap("closeAgentReply")
        tap("saveWorkout")
        XCTAssertTrue(element("homeWorkoutReply").waitForExistence(timeout: 8))
        captureEditorial("14 首页保留待确认", in: app)
        tap("homeWorkoutReply")
        XCTAssertTrue(element("agentAdjustmentReason").waitForExistence(timeout: 6))
        captureEditorial("15 首页查看提案", in: app)
        tap("closeAgentReply")
        app.tabBars.buttons["Personal Agent"].tap()
        XCTAssertTrue(element("inboxReply_awaiting_approval").waitForExistence(timeout: 8))
        captureEditorial("16 收件箱待确认", in: app)
        tap("inboxReply_awaiting_approval")
        tap("collaborationAccept")
        XCTAssertTrue(element("collaborationAccept").waitForNonExistence(timeout: 8))
        XCTAssertTrue(element("undoAgentReply").waitForExistence(timeout: 10))
        captureEditorial("17 采纳回执", in: app)
        tap("doneAgentReply")
        XCTAssertTrue(element("inboxReply_awaiting_approval").waitForNonExistence(timeout: 8))
        app.tabBars.buttons["训练"].tap()
        XCTAssertFalse(element("homeWorkoutReply").exists)
        tap("workoutFromPlan")
        XCTAssertTrue(element("trainingSetLabel4").waitForExistence(timeout: 8))
        XCTAssertTrue(element("trainingSetLabel3").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["55 kg · 10 次"].firstMatch.waitForExistence(timeout: 8))
        captureEditorial("10 采纳后第三组使用新重量", in: app)
        tap("askDuringWorkout")
        tap("workoutHelp_custom")
        let prompt = element("workoutHelpPrompt")
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertFalse(element("sendWorkoutHelp").isEnabled)
        prompt.tap()
        prompt.typeText("Next?")
        tap("collaborationRecipient")
        app.buttons["B"].firstMatch.tap()
        captureEditorial("05 自由提问与只读权限", in: app)
        tap("sendWorkoutHelp")
        XCTAssertTrue(element("workoutHelpStatus_queued").waitForExistence(timeout: 15))
        tap("saveWorkout")
        app.tabBars.buttons["饮食"].tap()
        _ = try await URLSession.shared.data(from: URL(string: url + "/health?fixture=answer")!)
        XCTAssertTrue(element("agentReplyBanner").waitForExistence(timeout: 20))
        captureEditorial("18 其他页面收到回复", in: app)
        XCTAssertTrue(element("agentReplyBanner").waitForNonExistence(timeout: 9))
        app.tabBars.buttons["训练"].tap()
        tap("homeWorkoutReply")
        XCTAssertTrue(app.staticTexts["本次还剩两组高位下拉。"].waitForExistence(timeout: 8))
        captureEditorial("06 查看回复与追问", in: app)
        tap("doneAgentReply")
        XCTAssertTrue(element("homeWorkoutReply").waitForNonExistence(timeout: 6))
        app.tabBars.buttons["Personal Agent"].tap()
        tap("inboxReply_completed")
        tap("askAgainInReply")
        let followUp = element("agentReplyInput")
        XCTAssertTrue(followUp.waitForExistence(timeout: 6))
        followUp.tap()
        followUp.typeText("Weight?")
        tap("sendAgentReply")
        XCTAssertTrue(element("replyChoice_5 kg").waitForExistence(timeout: 18))
        tap("closeAgentReply")
        tap("inboxReply_needs_input")
        tap("replyChoice_5 kg")
        captureEditorial("19 收件箱补充器械信息", in: app)
        tap("sendAgentReply")
        XCTAssertTrue(app.staticTexts["收到，每档 5 kg。本次目标仍为 55 kg。"].waitForExistence(timeout: 18))
        captureEditorial("20 同一事项追问结果", in: app)
        tap("doneAgentReply")
        XCTAssertFalse(element("inboxReply_needs_input").exists)
        app.tabBars.buttons["训练"].tap()
        XCTAssertFalse(element("homeWorkoutReply").exists)
        tap("workoutFromPlan")
        tap("finishWorkout")
        tap("confirmFinishWorkout")
        tap("dismissWorkoutSummary")
    }

    #endif

    @MainActor func testAgentKeyboard() async throws {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        continueAfterFailure = false
        #if targetEnvironment(simulator)
        guard let url = env["BOJI_TEST_URL"], url.hasPrefix("http://127.0.0.1:"),
              let code = env["BOJI_TEST_CODE"] else { throw XCTSkip("Run validate-agent-handoff.ts --composer") }
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", url,
            "-bojiPairCode", code, "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity",
            "-bojiHealthKitEnabled", "NO", "-bojiRestAlerts", "NO"]
        app.launch()
        defer { app.terminate() }
        #else
        guard env["BOJI_CHECK_KEYBOARD_ONLY"] == "1" else { throw XCTSkip("Requires an interactive device check") }
        app.activate()
        #endif
        let tab = app.tabBars.buttons["Personal Agent"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let field = app.descendants(matching: .any).matching(identifier: "collaborationPrompt").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        let send = app.buttons["sendCollaboration"].firstMatch
        field.tap()
        #if targetEnvironment(simulator)
        field.typeText("This is a multiline test\nContinue")
        #endif
        let keyboard = app.keyboards.firstMatch
        let dismiss = app.buttons["dismissAgentKeyboard"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 6))
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertTrue(send.isHittable)
        if keyboard.exists { XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1) }
        captureEditorial("Agent keyboard visible", in: app)
        dismiss.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
        XCTAssertTrue(send.isHittable)
        captureEditorial("Agent keyboard dismissed", in: app)
        #if targetEnvironment(simulator)
        XCTAssertTrue((field.value as? String)?.contains("Continue") == true)
        app.terminate()
        app.launchArguments = ["-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue((field.value as? String)?.contains("Continue") == true)
        field.tap()
        send.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "agentReceipt").firstMatch.waitForExistence(timeout: 12))
        #endif
    }

    #if !targetEnvironment(simulator)
    @MainActor func testTabSwitchingPerformance() async throws {
        guard #available(iOS 26.0, *),
              ProcessInfo.processInfo.environment["BOJI_CHECK_TABS"] == "1"
        else { throw XCTSkip("Opt-in tab switching check on a connected iPhone") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 12))
        let tabs = ["Personal Agent", "我的", "饮食", "训练"].map { bar.buttons[$0].firstMatch }
        XCTAssertTrue(tabs.last!.isSelected)
        if ProcessInfo.processInfo.environment["BOJI_TRACE_TABS"] == "1" {
            // Let the host attach Instruments after launch, outside the measured interval.
            print("BOJI_TRACE_READY")
            try await Task.sleep(for: .seconds(18))
        }
        let options = XCTMeasureOptions()
        options.iterationCount = 1
        measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app), XCTClockMetric()], options: options) {
            for tab in tabs {
                tab.tap()
                XCTAssertTrue(tab.isSelected)
            }
        }
    }

    @MainActor func testAgentKeyboardResponsiveness() throws {
        guard #available(iOS 26.0, *),
              ProcessInfo.processInfo.environment["BOJI_CHECK_KEYBOARD_ONLY"] == "1"
        else { throw XCTSkip("Manual, device-only keyboard performance check") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.activate()
        let tab = app.tabBars.buttons["Personal Agent"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        if !tab.isSelected { tab.tap() }
        let field = app.descendants(matching: .any).matching(identifier: "collaborationPrompt").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        let dismiss = app.buttons["dismissAgentKeyboard"].firstMatch
        if dismiss.exists { dismiss.tap() }
        let options = XCTMeasureOptions()
        options.iterationCount = 1
        measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app)], options: options) {
            field.tap()
            XCTAssertTrue(dismiss.waitForExistence(timeout: 4))
            dismiss.tap()
            XCTAssertTrue(dismiss.waitForNonExistence(timeout: 4))
        }
    }
    #endif

    #if targetEnvironment(simulator)
    @MainActor func testAgentPhoneHandoff() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["BOJI_TEST_URL"], url.hasPrefix("http://127.0.0.1:"),
              let code = env["BOJI_TEST_CODE"] else { throw XCTSkip("Run scripts/validate-agent-handoff.ts on a fresh simulator") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-bojiServiceURL", url, "-bojiPairCode", code,
                               "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let p6 = env["BOJI_TEST_COLLABORATION"] == "1"
        if p6 {
            let entry = app.buttons["collaborate_training_home"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 18))
            reveal(entry, in: app); entry.tap()
            let send = app.buttons["sendCollaboration"].firstMatch
            XCTAssertTrue(send.waitForExistence(timeout: 5)); reveal(send, in: app); send.tap()
            XCTAssertTrue(send.waitForNonExistence(timeout: 5))
            app.tabBars.buttons["Personal Agent"].tap()
            if env["BOJI_TEST_RESILIENCE"] == "1" {
                let pending = app.staticTexts["collaborationPending"].firstMatch
                XCTAssertTrue(pending.waitForExistence(timeout: 6))
                app.terminate()
                app.launchArguments = ["-bojiShowAgent", "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
                app.launch()
                XCTAssertTrue(pending.waitForExistence(timeout: 12))
                _ = try await URLSession.shared.data(from: URL(string: url + "/fixture/reconnect")!)
                let item = app.descendants(matching: .any).matching(identifier: "collaborationRow_needs_input").firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 30)); reveal(item, in: app); item.tap()
                let reply = app.descendants(matching: .any).matching(identifier: "collaborationReply").firstMatch
                XCTAssertTrue(reply.waitForExistence(timeout: 6)); reply.tap(); reply.typeText("30")
                app.buttons["collaborationSendReply"].tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            } else {
                let item = app.descendants(matching: .any).matching(identifier: "collaborationRow_awaiting_approval").firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 20)); reveal(item, in: app); item.tap()
            }
        }
        let accept = app.buttons[p6 ? "collaborationAccept" : "acceptScheduledProposal"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 18))
        reveal(accept, in: app); accept.tap()
        XCTAssertTrue(accept.waitForNonExistence(timeout: 8))
        if p6 { app.tabBars.buttons["训练"].tap() }
        let start = app.buttons["startScheduledWorkout_once"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        reveal(start, in: app); start.tap()
        confirmPlannedStart(in: app)
        XCTAssertTrue(app.staticTexts["trainingSetLabel3"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["showWorkoutDemo_lat"].exists)
        XCTAssertTrue(app.staticTexts["workoutElapsed"].exists)
        XCTAssertFalse(app.staticTexts["trainingSetLabel4"].exists)
        let live = env["BOJI_TEST_LIVE"] == "1"
        if live { _ = try await URLSession.shared.data(from: URL(string: url + "/fixture/offline")!) }
        for number in 1...2 {
            let skip = app.buttons["restSkip"].firstMatch
            if number > 1 && skip.waitForExistence(timeout: 3) { skip.tap() }
            openSetForEntry(number, in: app)
            let done = app.buttons["completeSet\(number)"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            reveal(done, in: app); done.tap()
            if live && number == 1 {
                let options = app.buttons["workoutOptions"].firstMatch
                XCTAssertTrue(options.waitForExistence(timeout: 6)); options.tap()
                let entry = app.buttons["collaborationWorkout"].firstMatch
                XCTAssertTrue(entry.waitForExistence(timeout: 5)); entry.tap()
                let prompt = app.descendants(matching: .any).matching(identifier: "collaborationPrompt").firstMatch
                XCTAssertTrue(prompt.waitForExistence(timeout: 5)); reveal(prompt, in: app); prompt.tap(); prompt.typeText("25")
                let send = app.buttons["sendCollaboration"].firstMatch
                reveal(send, in: app); send.tap()
                XCTAssertTrue(send.waitForNonExistence(timeout: 6))
            }
        }
        if live {
            _ = try await URLSession.shared.data(from: URL(string: url + "/fixture/reconnect")!)
            var observed = false
            for _ in 0..<35 {
                let (data, _) = try await URLSession.shared.data(from: URL(string: url + "/fixture/checked")!)
                if try JSONDecoder().decode([String:Bool].self, from: data)["ok"] == true { observed = true; break }
                try await Task.sleep(for: .seconds(1))
            }
            XCTAssertTrue(observed, "必须先成功同步两组实绩，再投递训练中的请求。")
        }
        app.buttons["finishWorkout"].firstMatch.tap()
        let finish = app.buttons["confirmFinishWorkout"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5)); finish.tap()
        XCTAssertTrue(app.buttons["dismissWorkoutSummary"].waitForExistence(timeout: 8))
        app.buttons["dismissWorkoutSummary"].tap()
        XCTAssertTrue(app.buttons["saveWorkout"].waitForNonExistence(timeout: 5))
    }
    #endif

    @MainActor func testTrainingCycleDaySelection() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity"]
        app.launch(); defer { app.terminate() }
        let title = app.staticTexts["trainingPlanTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["测试循环"].exists, "首页应显示当前计划，即使上次打开的是停用计划中的训练")
        XCTAssertEqual(title.label, "拉日", "应从刚练完的推日继续到拉日")
        app.buttons["nextTrainingDay"].tap()
        XCTAssertEqual(title.label, "休息日")
        XCTAssertFalse(app.buttons["workoutFromPlan"].exists)
        app.buttons["nextTrainingDay"].tap()
        XCTAssertEqual(title.label, "腿日")
        app.buttons["nextTrainingDay"].tap()
        XCTAssertEqual(title.label, "推日", "最后一天后回到第一天")
        app.buttons["previousTrainingDay"].tap()
        XCTAssertEqual(title.label, "腿日")
        app.buttons["trainingDayOverview"].tap()
        XCTAssertTrue(app.navigationBars["循环总览"].waitForExistence(timeout: 5))
        let pull = app.buttons["overviewDay2"]
        reveal(pull, in: app); pull.tap()
        XCTAssertTrue(app.navigationBars["循环总览"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.label, "拉日")
        app.buttons["trainingDayOverview"].tap()
        let exercise = app.buttons["overviewDay4Exercise2"]
        reveal(exercise, in: app); exercise.tap()
        XCTAssertTrue(app.buttons["recordPlanExercise2"].waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "腿日")
        XCTAssertEqual(app.buttons["workoutFromPlan"].label, "开始训练")
        reveal(app.buttons["recordPlanExercise2"], in: app); app.buttons["recordPlanExercise2"].tap()
        XCTAssertTrue(app.buttons["saveWorkout"].waitForExistence(timeout: 5), app.debugDescription)
        let active = app.staticTexts["activeTrainingSet"]
        XCTAssertTrue(active.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(active.label.contains("腿举"), active.label)
        XCTAssertFalse(app.alerts["还有未完成的训练"].exists)
    }

    #if targetEnvironment(simulator)
    @MainActor func testStartNextDayFromReceipt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiReviewReportValidation", "-bojiCompletedCycle",
                               "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let review = app.buttons["reviewCompletedWorkout"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.tap()
        openReviewEditor(in: app)
        let save = app.buttons["finishWorkout"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        leaveWorkoutReview(in: app)
        app.buttons["previewNextTrainingDay"].tap()
        XCTAssertEqual(app.staticTexts["trainingPlanTitle"].label, "推日")
        let start = app.buttons["workoutFromPlan"]
        XCTAssertEqual(start.label, "开始训练")
        start.tap()
        let confirm = app.buttons["confirmStartWorkout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        XCTAssertEqual(confirm.label, "开始本次训练")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["workoutElapsed"].waitForExistence(timeout: 5))
    }

    @MainActor func testTrainingInsightCards() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiInsightValidation",
                               "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let forecast = app.buttons["forecastDetails"]
        XCTAssertTrue(forecast.waitForExistence(timeout: 12))
        if app.staticTexts["trainingPlanTitle"].label != "拉日" {
            app.buttons["trainingDay_pull"].tap()
            XCTAssertTrue(forecast.waitForExistence(timeout: 4))
        }
        forecast.tap()
        XCTAssertTrue(app.staticTexts["逐组时间预算"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["第 1 组"].exists)
        XCTAssertTrue(app.staticTexts["未分配时间"].exists)
        captureEditorial("训练用时", in: app)
        app.buttons["movementTime_0"].tap()
        XCTAssertFalse(app.staticTexts["第 1 组"].exists)
        app.buttons["动作强度"].tap()
        XCTAssertTrue(app.staticTexts["逐组强度"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["7.5"].exists)
        captureEditorial("动作强度", in: app)
        app.buttons["chooseMovement"].tap()
        app.buttons["高位下拉"].tap()
        XCTAssertTrue(app.staticTexts["noEffortHistory"].waitForExistence(timeout: 4))
        let close = app.buttons["closeInsight"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        app.buttons["recoveryDetails"].tap()
        XCTAssertTrue(app.buttons["muscle_lats"].waitForExistence(timeout: 5))
        captureEditorial("肌群恢复参考", in: app)
        app.buttons["muscle_biceps"].tap()
        XCTAssertEqual(app.staticTexts["focusMuscle"].label, "肱二头肌")
        captureEditorial("切换肌群", in: app)
        app.buttons["recoveryMethod"].tap()
        XCTAssertTrue(app.staticTexts["recoveryFormula"].waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["confirmStartWorkout"].exists)
        XCTAssertEqual(app.buttons["workoutFromPlan"].label, "开始训练")
        app.buttons["trainingDay_legs"].tap()
        XCTAssertTrue(forecast.waitForExistence(timeout: 4))
        forecast.tap()
        app.buttons["动作强度"].tap()
        XCTAssertTrue(app.staticTexts["noEffortHistory"].waitForExistence(timeout: 4))
        close.tap()
    }

    @MainActor func testWorkoutStartConfirmation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiDisableSyncPolling",
                               "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let start = app.buttons["workoutFromPlan"]
        let cancel = app.buttons["cancelStartWorkout"]
        let confirm = app.buttons["confirmStartWorkout"]
        let back = app.buttons["saveWorkout"]
        let elapsed = app.staticTexts["workoutElapsed"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertEqual(start.label, "开始训练")
        XCTAssertEqual(start.frame.height, 52, accuracy: 1)
        XCTAssertEqual(start.frame.minX, 18, accuracy: 1)
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].exists)
        captureEditorial("训练首页单按钮", in: app)
        start.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["trainingPreFlight"].waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "开始本次训练")
        XCTAssertEqual(cancel.label, "先不练")
        XCTAssertGreaterThanOrEqual(confirm.frame.minX - cancel.frame.maxX, 14)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        XCTAssertTrue(cancel.isHittable && confirm.isHittable)
        captureEditorial("开练点按确认", in: app)
        cancel.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertEqual(start.label, "开始训练")
        XCTAssertFalse(back.exists)
        start.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        // SwiftUI's large detent does not always expose an XCUIElementTypeSheet.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
        top.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0.05)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertEqual(start.label, "开始训练")
        start.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.doubleTap()
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        captureEditorial("已开始训练", in: app)
        back.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "继续当前训练")
        let legs = app.buttons["trainingDay_legs"]
        XCTAssertTrue(legs.waitForExistence(timeout: 5))
        legs.tap()
        XCTAssertEqual(start.label, "开始训练")
        start.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "结束旧训练并开始")
        XCTAssertTrue(app.staticTexts["开始本次训练将自动结束旧训练（已有记录会保留）"].exists)
        captureEditorial("旧训练保护", in: app)
        cancel.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        app.buttons["trainingDay_pull"].tap()
        XCTAssertEqual(start.label, "继续当前训练")
        start.tap()
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.exists)
    }
    #endif

    @MainActor func testTrainingPolishStartFinishAndReview() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let start = app.buttons["workoutFromPlan"]
        let confirm = app.buttons["confirmStartWorkout"]
        let back = app.buttons["saveWorkout"]
        let finish = app.buttons["finishWorkout"]
        let celebration = app.descendants(matching: .any).matching(identifier: "setCelebration").firstMatch
        let elapsed = app.staticTexts["workoutElapsed"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        app.buttons["trainingDayOverview"].tap()
        let legs = app.buttons["overviewDay4"]; reveal(legs, in: app); legs.tap()
        start.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let estimate = app.staticTexts["trainingPreFlight"]
        XCTAssertTrue(estimate.waitForExistence(timeout: 5))
        XCTAssertTrue(estimate.label.contains("预计") && estimate.label.contains("分钟"))
        XCTAssertTrue(app.staticTexts["预估消耗"].exists || app.staticTexts["本次计划容量"].exists)
        captureEditorial("P2 战前简报", in: app)
        app.buttons["cancelStartWorkout"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertEqual(start.label, "开始训练")
        start.tap(); confirmPlannedStart(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5), "确认开练后立即计时。")
        back.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "继续当前训练", "已确认开练的训练退出后可继续。")

        start.tap()
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.exists, "已在计时的训练不能重复确认。")
        func complete(_ number: Int) {
            if app.buttons["restChip"].exists {
                let skip = app.buttons["restSkip"]
                XCTAssertTrue(skip.waitForExistence(timeout: 3))
                skip.tap()
                XCTAssertTrue(app.buttons["restChip"].waitForNonExistence(timeout: 3))
            }
            openSetForEntry(number, in: app)
            let button = app.buttons["completeSet\(number)"].firstMatch
            reveal(button, in: app); button.tap()
        }
        complete(1)
        XCTAssertTrue(celebration.exists || celebration.waitForExistence(timeout: 1.5))
        XCTAssertTrue(celebration.label.contains("开门红"))
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        XCTAssertTrue(celebration.waitForNonExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "继续当前训练")
        start.tap()
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.exists, "继续训练应直接进入。")
        XCTAssertTrue(finish.isHittable)
        finish.tap(); app.buttons["cancelFinishWorkout"].firstMatch.tap()

        let firstHeader = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setHeader_")).firstMatch
        reveal(firstHeader, in: app); firstHeader.tap()
        complete(1); complete(1)
        XCTAssertFalse(celebration.exists, "取消后重新勾选应保留首次完成时间。"); XCTAssertFalse(app.buttons["restChip"].exists)
        complete(2); complete(3)
        XCTAssertTrue(celebration.exists || celebration.waitForExistence(timeout: 1.5))
        XCTAssertTrue(celebration.label.contains("全部拿下"))
        complete(1); complete(2); complete(3)
        XCTAssertEqual(finish.label, "完成")
        XCTAssertTrue(finish.isHittable, "滚到最后一个动作时仍应能点到结束入口。")
        let finishAtEnd = app.buttons["finishCompletedWorkout"]
        reveal(finishAtEnd, in: app); XCTAssertTrue(finishAtEnd.isHittable)
        finishAtEnd.tap()
        let done = app.buttons["dismissWorkoutSummary"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["workoutSummaryRecords"].exists, "第一次练这些动作不应报 PR。")
        done.tap()
        XCTAssertTrue(app.buttons["reviewCompletedWorkout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["trainingCompletedToday"].exists)
        XCTAssertFalse(app.buttons["openPlanExercise1"].exists)
        XCTAssertFalse(start.exists, "有下一天时，完赛票根接管开始按钮。")
        app.buttons["reviewCompletedWorkout"].tap()
        XCTAssertTrue(app.staticTexts["workoutReviewTitle"].waitForExistence(timeout: 5))
        XCTAssertFalse(finish.exists, "独立回顾页保持只读。")
        app.buttons["workoutReviewOptions"].tap()
        app.buttons["editWorkoutRecord"].firstMatch.tap()
        XCTAssertTrue(finish.waitForExistence(timeout: 5)); XCTAssertEqual(finish.label, "保存")
        finish.tap()
        XCTAssertTrue(app.navigationBars["训练回顾"].waitForExistence(timeout: 5)); XCTAssertFalse(done.exists)
        app.navigationBars["训练回顾"].buttons.firstMatch.tap()
        app.buttons["previewNextTrainingDay"].tap()
        XCTAssertEqual(app.staticTexts["trainingPlanTitle"].label, "推日")
        XCTAssertEqual(start.label, "开始训练")

        start.tap(); confirmPlannedStart(in: app)
        openSetForEntry(1, in: app)
        let reps = app.buttons["次数Plus"].firstMatch
        reveal(reps, in: app); reps.tap()
        XCTAssertTrue(elapsed.exists, "输入第一组实际值时计时保持运行。")
        back.tap(); XCTAssertTrue(start.waitForExistence(timeout: 5)); XCTAssertEqual(start.label, "继续当前训练")
        start.tap(); XCTAssertTrue(finish.waitForExistence(timeout: 5)); XCTAssertFalse(confirm.exists)
        openSetForEntry(1, in: app)
        XCTAssertEqual(app.textFields["次数"].firstMatch.value as? String, "13")
        XCTAssertFalse(app.buttons["startPlannedWorkout"].exists)
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        finish.tap(); app.buttons["confirmFinishWorkout"].firstMatch.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5)); XCTAssertFalse(done.exists, "0 组结束不打开结算页。")
    }

    @MainActor func testTrainingReviewReportEditorialFlow() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiReviewReportValidation", "-bojiDisableSyncPolling",
                               "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        let receipt = app.staticTexts["trainingCompletedToday"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 8))
        let wave = app.staticTexts["receiptSetWaveform"]
        XCTAssertTrue(wave.exists); XCTAssertTrue(wave.label.contains("16 组"))
        captureEditorial("P1 十六组完赛票根", in: app)
        XCTAssertFalse(app.buttons["openPlanExercise1"].exists)
        app.buttons["reviewCompletedWorkout"].tap()
        XCTAssertTrue(app.staticTexts["workoutReviewTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["workoutReviewBento"].firstMatch.exists)
        for id in ["workoutReviewGroupCount", "workoutDuration"] {
            let reading = app.staticTexts[id]
            XCTAssertTrue(reading.exists)
            XCTAssertGreaterThan(reading.frame.width, 0)
            XCTAssertLessThanOrEqual(reading.frame.maxX, app.frame.maxX)
        }
        captureEditorial("P1 训练期刊回顾", in: app)
        XCTAssertFalse(app.buttons["addExercise"].exists)
        app.navigationBars["训练回顾"].buttons.firstMatch.tap()

        app.tabBars.buttons["我的"].tap()
        let report = app.buttons["openTrainingReport"]
        reveal(report, in: app); report.tap()
        XCTAssertTrue(app.navigationBars["训练报告"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["trainingReportPoster_1"].firstMatch.exists)
        captureEditorial("P3 年鉴故事海报", in: app)
        app.buttons["trainingReportPeriod_days90"].tap()
        let next = app.buttons["trainingReportNext"]
        let pager = app.descendants(matching: .any)["trainingReportStoryPager"].firstMatch
        XCTAssertTrue(pager.exists)
        next.tap()
        XCTAssertTrue(app.buttons["trainingReportFavorite"].waitForExistence(timeout: 5))
        pager.swipeRight()
        let progress = app.descendants(matching: .any)["trainingReportPageProgress"].firstMatch
        let firstPage = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "第 1 张"), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [firstPage], timeout: 5), .completed)
        next.tap()
        XCTAssertTrue(app.buttons["trainingReportFavorite"].waitForExistence(timeout: 5))
        app.buttons["trainingReportMode"].tap()
        let best = app.buttons["trainingReportBestSession"]
        reveal(best, in: app); best.tap()
        XCTAssertTrue(app.staticTexts["workoutReviewTitle"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["workoutReviewTitle"].label, "拉日 · 十六组")
    }

    @MainActor func testStandaloneTrainingDaySelectionFromDetails() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDaySelectionValidation", "-bojiLegacyDaySelection", "-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity"]
        app.launch(); defer { app.terminate() }
        let library = app.buttons["openProgramLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 8)); library.tap()
        let pull = app.buttons["libraryPlan_validation-legacy-pull"]
        reveal(pull, in: app); pull.tap()
        // The sheet's plan detail sits above a training page with the same controls.
        func detail(_ query: XCUIElementQuery) -> XCUIElement {
            query.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? query.firstMatch
        }
        func checkDay(_ name: String) {
            XCTAssertTrue(app.staticTexts.matching(identifier: "trainingPlanTitle")
                .matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.waitForExistence(timeout: 5))
        }
        checkDay("拉日")
        detail(app.buttons.matching(identifier: "nextTrainingDay")).tap()
        checkDay("腿日")
        detail(app.buttons.matching(identifier: "previousTrainingDay")).tap()
        checkDay("拉日")
        detail(app.buttons.matching(identifier: "trainingDayOverview")).tap()
        XCTAssertTrue(app.navigationBars["训练日总览"].waitForExistence(timeout: 5))
        let push = app.buttons["overviewDay1Exercise1"]
        reveal(push, in: app); push.tap()
        let record = app.buttons["recordPlanExercise1"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        checkDay("推日")
        reveal(record, in: app); record.tap()
        let active = app.staticTexts["activeTrainingSet"]
        XCTAssertTrue(active.waitForExistence(timeout: 8)); XCTAssertTrue(active.label.contains("俯卧撑"), active.label)
    }

    @MainActor func testPlanDraftRecoveryAndTargets() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch; XCTAssertTrue(button.waitForExistence(timeout: 6), id)
            if !["trainingOptions", "closeProgramEditor", "saveTrainingProgram", "finishTemplateSelection", "keepProgramDraft", "discardProgramDraft"].contains(id) { reveal(button, in: app) }
            button.tap()
        }
        func fill(_ id: String, _ value: String) {
            let field = app.textFields[id]; reveal(field, in: app); replace(field, with: value)
            let done = app.buttons["完成输入"].firstMatch
            if done.exists { done.tap() }
        }
        func search(_ id: String, _ name: String) {
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5)); replace(field, with: name)
            tap("exercise_" + id)
        }
        func capture(_ name: String) { let item = XCTAttachment(screenshot: app.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item) }
        tap("trainingOptions"); app.buttons["新建计划"].tap()
        XCTAssertTrue(app.textFields["programTitle"].waitForExistence(timeout: 6))
        fill("programTitle", "草稿恢复验收计划")
        tap("saveTrainingProgram")
        XCTAssertTrue(app.alerts["请检查计划"].waitForExistence(timeout: 4)); app.alerts.buttons["知道了"].tap()
        tap("addProgramDay")
        XCTAssertTrue(app.textFields["trainingDayName"].waitForExistence(timeout: 4))
        fill("trainingDayName", "核心与力量")
        tap("addTemplateExercise")
        search("hanging-knee-raise", "悬垂举膝")
        search("plank", "平板支撑")
        search("assisted-pull-up", "辅助引体向上")
        search("barbell-squat", "杠铃深蹲")
        XCTAssertEqual(app.staticTexts["templateAddedCount"].label, "已添加 4 个动作")
        capture("01 连续添加四个动作"); tap("finishTemplateSelection")
        tap("templateExercise1")
        XCTAssertTrue(app.textFields["目标次数"].exists); XCTAssertFalse(app.textFields["目标重量"].exists)
        tap("addTemplateLoad"); fill("附加重量", "5")
        fill("目标次数", "12")
        XCUIDevice.shared.press(.home); Thread.sleep(forTimeInterval: 1); app.activate()
        XCTAssertTrue(app.textFields["trainingDayName"].waitForExistence(timeout: 5))
        // Terminate the process, rather than just dismissing the sheet: draft must already be on disk.
        Thread.sleep(forTimeInterval: 1); app.terminate(); app.launch()
        tap("resumeProgramDraft")
        XCTAssertTrue(app.textFields["trainingDayName"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.textFields["trainingDayName"].value as? String, "核心与力量")
        tap("templateExercise1")
        XCTAssertEqual(app.textFields["目标次数"].value as? String, "12")
        XCTAssertEqual(app.textFields["附加重量"].value as? String, "5")
        capture("02 进程重启后恢复训练日与目标")
        tap("replaceTemplateExercise"); search("plank", "平板支撑")
        reveal(app.textFields["目标时间"], in: app)
        XCTAssertTrue(app.textFields["目标时间"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["目标次数"].exists); XCTAssertFalse(app.textFields["附加重量"].exists)
        fill("目标时间", "30")
        tap("templateExercise3")
        reveal(app.textFields["辅助重量"], in: app)
        XCTAssertTrue(app.textFields["辅助重量"].waitForExistence(timeout: 3)); XCTAssertTrue(app.textFields["目标次数"].exists)
        tap("templateExercise4")
        reveal(app.textFields["目标重量"], in: app)
        XCTAssertTrue(app.textFields["目标重量"].waitForExistence(timeout: 3))
        fill("目标重量", "40.5")
        fill("目标次数", "8")
        capture("03 动作对应字段与更换后目标清理")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("programDayOptions1"); app.buttons["复制训练日"].tap()
        tap("editProgramDay2")
        fill("trainingDayName", "第二训练日")
        tap("templateExerciseOptions4"); app.buttons["上移"].tap()
        XCTAssertTrue(app.buttons["templateExercise3"].label.contains("杠铃深蹲"))
        capture("04 复制训练日与动作排序")
        tap("saveTrainingProgram")
        XCTAssertTrue(app.buttons["openProgramLibrary"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["resumeProgramDraft"].exists)
        app.terminate(); app.launch(); tap("openProgramLibrary")
        XCTAssertTrue(app.staticTexts["草稿恢复验收计划"].firstMatch.waitForExistence(timeout: 5))
        capture("05 保存后计划库保留正式计划")
        tap("newTrainingProgram"); fill("programTitle", "丢弃验收草稿")
        tap("closeProgramEditor"); tap("keepProgramDraft")
        tap("libraryDraft_new-training-program")
        XCTAssertEqual(app.textFields["programTitle"].value as? String, "丢弃验收草稿")
        tap("closeProgramEditor"); tap("discardProgramDraft")
        XCTAssertFalse(app.buttons["libraryDraft_new-training-program"].waitForExistence(timeout: 2))
        capture("06 丢弃草稿后正式计划仍保留")
    }


    @MainActor func testInvalidPairingInvitations() throws {
        func invite(_ overrides: [String: Any]) throws -> String {
            let payload: [String: Any] = ["version": 1, "serviceName": "错误邀请验收", "baseURL": "https://boji.test", "code": "abcdefgh12345678", "expiresAt": "2099-01-01T00:00:00Z"]
            let bytes = try JSONSerialization.data(withJSONObject: payload.merging(overrides) { _, new in new })
            return "boji://connect?invite=" + bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let invalid = ["boji://connect?invite=not-json", try invite(["version": 2]), try invite(["expiresAt": "2000-01-01T00:00:00Z"]), try invite(["baseURL": "http://example.com"])]
        let app = XCUIApplication(); defer { app.terminate() }
        for url in invalid {
            app.launchArguments = ["-bojiDisableSyncPolling", "-bojiInvitationURL", url]; app.launch()
            XCTAssertTrue(app.alerts["波吉"].waitForExistence(timeout: 12))
            XCTAssertFalse(app.buttons["confirmInvitation"].exists)
            app.terminate()
        }
    }

    /// QR payload enters the production parser/confirmation view; a simulator has no physical camera.
    @MainActor func testQRPairRetryAndPhoneReceipt() async throws {
        struct Connection: Decodable { var invitationURL: String, validationURL: String, triggerToken: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        let baseArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launchArguments = baseArguments + ["-bojiInvitationURL", config.invitationURL]; app.launch()
        defer { app.terminate() }
        func trigger(_ mode: String) async throws {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL + "/" + mode)))
            request.httpMethod = "POST"; request.setValue(config.triggerToken, forHTTPHeaderField: "X-Validation-Token")
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        func expectReceipt(_ value: String) {
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value), object: app.staticTexts["phoneReceiptStatus"])], timeout: 20), .completed)
        }
        func openSettings() {
            XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 15)); app.tabBars.buttons["我的"].tap()
            XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5)); app.buttons["settings"].tap()
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
        XCTAssertTrue(app.staticTexts["invitationServiceName"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["invitationServiceURL"].label, "http://localhost:8894")
        XCTAssertFalse(app.staticTexts["pairingStatus"].exists); capture("QR 01 扫码后必须核对并确认")
        app.buttons["confirmInvitation"].tap()
        XCTAssertTrue(app.staticTexts["隔离验收：首次配对响应丢失，请重试"].waitForExistence(timeout: 15))
        capture("QR 02 首次响应丢失可安全重试")
        app.buttons["confirmInvitation"].tap()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 15))
        try await trigger("retry")
        openSettings(); expectReceipt("本机已保存 · 回执待重试"); capture("Receipt 01 已保存本机但回执尚未送达")
        app.terminate(); app.launchArguments = baseArguments; app.launch()
        openSettings(); expectReceipt("本机已保存 · 回执待重试")
        try await trigger("pending"); capture("Receipt 02 重启后保留待发送回执")
        try await trigger("resume"); app.buttons["立即同步"].tap(); expectReceipt("本机保存回执已送达资料服务")
        try await trigger("saved"); capture("Receipt 03 MCP 独立确认手机已保存")
        try await trigger("agent")
        try await trigger("verified")
        for _ in 0..<4 where !app.buttons["目标与偏好"].isHittable { app.swipeDown() }
        app.buttons["目标与偏好"].tap()
        let goal = app.textFields["profileGoal"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "MCP 版本 2 已回到手机"), object: goal)], timeout: 20), .completed)
        capture("Receipt 04 MCP 新版本自动保存并回传精确版本回执")
        try await trigger("hold-writes")
        replace(goal, with: "本机冲突草稿")
        app.buttons["saveProfile"].tap()
        try await trigger("conflict")
        let syncStatus = app.staticTexts["syncStatus"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "有 1 条修改需要合并"), object: syncStatus)], timeout: 20), .completed)
        try await trigger("conflict-unacknowledged"); capture("Receipt 05 冲突版本未应用不发送保存回执")
        let conflict = app.buttons["我的目标与偏好"]
        reveal(conflict, in: app); conflict.tap()
        let useRemote = app.buttons["使用在线内容"]; reveal(useRemote, in: app); useRemote.tap()
        try await trigger("resolved"); capture("Receipt 06 解决冲突后才确认在线版本已保存")
    }

    /// Uses the already-paired physical phone; creates and archives one clearly labelled test note.
    @MainActor func testPhysicalSyncRoundTrip() async throws {
        struct Connection: Decodable { var validationURL: String, triggerToken: String, noteTitle: String }
        struct AgentReply: Decodable { var recordID: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication(); app.launchArguments = ["-bojiDisableSyncPolling"]; app.launch()
        defer { app.terminate() }
        func trigger(_ mode: String) async throws -> Data {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL + "/__sync-validation/" + mode)))
            request.httpMethod = "POST"; request.setValue(config.triggerToken, forHTTPHeaderField: "X-Validation-Token")
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200); return data
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5)); app.buttons["settings"].tap()
        let status = app.staticTexts["syncStatus"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "已同步到资料服务"), object: status)], timeout: 20), .completed)
        capture("Physical 01 资料服务已配对且完成同步")
        app.navigationBars["设置"].buttons["完成"].tap()
        openRecords(app, "笔记")
        reveal(app.buttons["newPage"], in: app); app.buttons["newPage"].tap(); replace(app.textFields["pageTitle"], with: config.noteTitle)
        let body = app.textViews["pageBody"]; body.tap(); body.typeText("Phone to MCP sync test.")
        app.buttons["savePage"].tap(); capture("Physical 02 手机创建独立测试笔记")
        let response = try JSONDecoder().decode(AgentReply.self, from: await trigger("agent"))
        // Polling is disabled: this must arrive through the normal server event notification.
        try await Task.sleep(for: .seconds(3))
        let row = app.buttons["record_" + response.recordID]; XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        XCTAssertEqual(app.textViews["pageBody"].value as? String, "MCP to iPhone sync confirmed.")
        capture("Physical 03 当前 Codex 经 MCP 回写自动返回 iPhone")
        _ = try await trigger("verified")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        _ = try await trigger("cleanup")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)], timeout: 15), .completed)
        capture("Physical 04 测试笔记已归档，保留真实训练")
    }



    /// Real iOS persistence + HTTP outbox + MCP round trip, with synthetic isolated data.
    @MainActor func testSyncStatusAndRoundTrip() async throws {
        struct Connection: Decodable { var baseURL: String, code: String, triggerToken: String, validationURL: String; var legacyReceipts: Bool? }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        defer { app.terminate() }
        func trigger(_ mode: String) async throws {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL + "/__sync-validation/" + mode)))
            request.httpMethod = "POST"; request.setValue(config.triggerToken, forHTTPHeaderField: "X-Validation-Token")
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        func expectStatus(_ text: String) {
            let status = app.staticTexts["syncStatus"]
            let match = NSPredicate(format: "label == %@", text)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: match, object: status)], timeout: 15), .completed)
        }
        func openPreferences() {
            let preferences = app.buttons["目标与偏好"]
            // 点同步会让 Form 滚到中段，顶部行可能已被系统移出可访问性树。
            for _ in 0..<4 where !preferences.isHittable { app.swipeDown() }
            XCTAssertTrue(preferences.waitForExistence(timeout: 5)); preferences.tap()
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5)); app.buttons["settings"].tap()
        XCTAssertTrue(app.staticTexts["pairingStatus"].waitForExistence(timeout: 10))
        expectStatus("连接中断 · 本地记录可用")
        if config.legacyReceipts == true { XCTAssertEqual(app.staticTexts["phoneReceiptStatus"].label, "服务器暂不支持手机保存回执") }
        XCTAssertFalse(app.staticTexts["已同步到资料服务"].exists); capture("Sync 01 配对成功但首次同步失败")
        try await trigger("online"); app.buttons["立即同步"].tap(); expectStatus("已同步到资料服务")
        capture("Sync 02 后台确认同步成功")
        try await trigger("offline")
        openPreferences()
        let goal = app.textFields["profileGoal"]; XCTAssertTrue(goal.waitForExistence(timeout: 5)); goal.tap(); goal.typeText("手机写入验收 · 合成资料")
        app.buttons["saveProfile"].tap()
        expectStatus("已保存本机 · 1 条修改尚未同步"); capture("Sync 03 离线修改留在待同步队列")
        try await trigger("online"); app.buttons["立即同步"].tap(); expectStatus("已同步到资料服务")
        try await trigger("agent")
        // No manual sync here: server event notification must pull the MCP write back to iOS.
        try await Task.sleep(for: .seconds(2))
        openPreferences()
        let returned = app.textFields["profileGoal"]; XCTAssertTrue(returned.waitForExistence(timeout: 5))
        XCTAssertEqual(returned.value as? String, "Agent 回写验收 · 合成资料"); capture("Sync 04 MCP 回写由实时通知返回手机")
        try await trigger("verified")
        // F-0: the Agent also wrote profile.nutritionTargets. Editing the goal on the phone must not drop it.
        // Append rather than replace: where the cursor lands in a multi-line field is not stable.
        returned.tap(); returned.typeText(" · 手机二次修改")
        app.buttons["saveProfile"].tap()
        let syncNow = app.buttons["立即同步"]; reveal(syncNow, in: app); syncNow.tap(); expectStatus("已同步到资料服务")
        try await trigger("preserved"); capture("Sync 05 手机保存后保留未建模字段")
    }

    /// Dedicated-simulator review with the copied, isolated simple-flow workspace.
    @MainActor func testGymModeReview() async throws {
        struct Connection: Decodable { var baseURL: String, code: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableCloudMigration", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        defer { app.terminate() }
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func gone(_ element: XCUIElement) async throws {
            for _ in 0..<30 {
                if !element.exists { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertFalse(element.exists)
        }
        func remaining() -> Int {
            let text = app.staticTexts["restRemaining"].label
            return Int(text.filter(\.isNumber)) ?? -1
        }
        XCTAssertTrue(app.buttons["workoutFromPlan"].waitForExistence(timeout: 20))
        app.buttons["workoutFromPlan"].tap()
        confirmPlannedStart(in: app)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.firstMatch.isHittable)
        XCTAssertTrue(app.buttons["saveWorkout"].isHittable)
        XCTAssertTrue(app.buttons["workoutOptions"].isHittable)
        app.buttons["workoutOptions"].tap(); app.buttons["训练信息"].tap()
        XCTAssertTrue(app.textFields["workoutTitle"].waitForExistence(timeout: 5)); capture("Gym 01 浅色训练信息")
        app.navigationBars["训练信息"].buttons["完成"].tap()
        let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setOptions_")).firstMatch
        reveal(options, in: app); options.tap(); app.buttons["replaceExercise"].tap()
        XCTAssertTrue(app.navigationBars["换个动作"].waitForExistence(timeout: 5)); capture("Gym 02 浅色替换选择")
        app.navigationBars["换个动作"].buttons["取消"].tap()
        reveal(app.buttons["addExercise"], in: app); app.buttons["addExercise"].tap()
        XCTAssertTrue(app.navigationBars["选择动作"].waitForExistence(timeout: 5)); capture("Gym 03 浅色动作库")
        app.navigationBars["选择动作"].buttons["取消"].tap()
        openSetForEntry(1, in: app)
        reveal(app.buttons["重量Plus"], in: app); app.buttons["重量Plus"].tap()
        XCTAssertEqual(app.textFields["重量"].value as? String, "42.5")
        app.buttons["重量Minus"].tap(); XCTAssertEqual(app.textFields["重量"].value as? String, "40")
        app.buttons["重量Plus"].tap(); app.buttons["次数Plus"].tap()
        XCTAssertEqual(app.textFields["次数"].value as? String, "11")
        capture("Gym 04 目标转实际与深色状态栏")
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app); app.buttons["completeSet1"].firstMatch.tap()
        allowNotificationsIfAsked()
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 3)); app.buttons["restChip"].tap()
        XCTAssertTrue(app.staticTexts["restRemaining"].waitForExistence(timeout: 4))
        let before = remaining()
        reveal(app.buttons["restAdd30"], in: app); app.buttons["restAdd30"].tap()
        XCTAssertGreaterThan(remaining(), before + 20)
        app.buttons["restPreset"].tap(); app.buttons["60 秒"].tap()
        XCTAssertTrue(app.buttons["restPreset"].label.contains("60")); capture("Gym 05 休息卡片加时与默认时长")
        let headers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setHeader_"))
        // 完成后第一组自动收起、第二组自动展开；取消第一组前先手动展开它。
        XCTAssertTrue(app.buttons["quickEditSet2"].waitForExistence(timeout: 3)); XCTAssertFalse(app.buttons["completeSet1"].exists)
        XCTAssertEqual(headers.element(boundBy: 0).value as? String, "收起")
        let firstHeader = headers.element(boundBy: 0); reveal(firstHeader, in: app); firstHeader.tap()
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app); app.buttons["completeSet1"].firstMatch.tap()
        try await gone(app.buttons["restChip"])
        let second = headers.element(boundBy: 1); reveal(second, in: app); second.tap()
        openSetForEntry(2, in: app)
        reveal(app.buttons["completeSet2"], in: app); app.buttons["completeSet2"].tap()
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 3)); app.buttons["restChip"].tap()
        XCTAssertTrue(app.staticTexts["restRemaining"].waitForExistence(timeout: 3))
        XCTAssertLessThanOrEqual(remaining(), 60); XCTAssertGreaterThan(remaining(), 45)
        reveal(app.buttons["restSkip"], in: app); app.buttons["restSkip"].tap(); try await gone(app.buttons["restChip"])
        XCTAssertTrue(app.buttons["startSet3"].waitForExistence(timeout: 3), "完成第二组后没有自动展开第三组。")
        openSetForEntry(3, in: app)
        reveal(app.buttons["completeSet3"], in: app); app.buttons["completeSet3"].tap()
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 3)); app.buttons["restChip"].tap()
        // Background return keeps the absolute end time; wait for natural expiry as well.
        let preBackground = remaining()
        XCUIDevice.shared.press(.home); try await Task.sleep(for: .seconds(3)); app.activate()
        XCTAssertLessThan(remaining(), preBackground)
        capture("Gym 06 后台返回倒计时")
        // 建议时长到了不自动结束：改为「已休息」正数计时，点「结束休息」才收起。
        XCTAssertTrue(app.buttons["startSet1"].waitForExistence(timeout: 65), "建议休息时间到后没有恢复开始按钮。")
        app.buttons["restChip"].tap()
        XCTAssertTrue(app.staticTexts["restOvertime"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["restChip"].exists); XCTAssertFalse(app.buttons["restAdd30"].exists)
        capture("Gym 06b 建议时间到后正数计时")
        reveal(app.buttons["restSkip"], in: app); app.buttons["restSkip"].tap(); try await gone(app.buttons["restChip"])
        XCTAssertFalse(app.staticTexts["restRemaining"].exists)
        // 完成第 3 组后会自动回到还没做完的第 1 组。
        let first = headers.element(boundBy: 0); reveal(first, in: app)
        XCTAssertEqual(first.value as? String, "展开", "第 3 组完成后没有回到未完成的第 1 组。")
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app); app.buttons["completeSet1"].firstMatch.tap()
        XCTAssertFalse(app.buttons["restChip"].exists)
        capture("Gym 07 全部完成后无休息")
        app.buttons["saveWorkout"].tap()
        openRecords(app, "训练")
        XCTAssertTrue(app.staticTexts["weeklyTotalSets"].waitForExistence(timeout: 5)); reveal(app.staticTexts["weeklyTotalSets"], in: app)
        XCTAssertEqual(app.staticTexts["weeklyTotalSets"].label, "52")
        XCTAssertEqual(app.staticTexts["weeklySessions"].label, "3"); capture("Gym 08 本周肌群热图")
        app.tabBars.buttons["饮食"].tap()
        XCTAssertTrue(app.staticTexts["dailyCalories"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["dailyCalories"].label, "420")
        capture("Gym 09 已吃汇总与缺失营养")
        reveal(app.buttons["meal_design-candidate"], in: app)
        XCTAssertTrue(app.buttons["meal_design-planned"].exists)
        capture("Gym 09B 计划吃与备选时间轴")
        app.buttons["newMealPhoto"].tap()
        XCTAssertTrue(app.textFields["mealTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["时间与状态"].firstMatch.waitForExistence(timeout: 3))
        capture("Gym 10 模拟器拍照入口降级为照片选择")
    }

    /// Current simplified App acceptance. Uses synthetic records and never contacts a model worker.
    @MainActor func testSimpleTrainingFlow() async throws {
        struct Connection: Decodable { var baseURL: String, code: String, triggerToken: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableCloudMigration", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        // System notification permission overlays the brief celebration on a fresh install.
        // Rest/Live Activity permissions are exercised separately in testLiveActivityRestTimer.
        app.launchArguments += ["-bojiRestAlerts", "NO"]
        app.launch()
        func snapshot() async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.baseURL + "/validation/training-snapshot")))
            request.setValue("Bearer " + config.triggerToken, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        func workout(_ snapshot: [String: Any]) -> [String: Any] { (snapshot["currentWorkout"] as? [String: Any])?["data"] as? [String: Any] ?? [:] }
        func exercises(_ snapshot: [String: Any]) -> [[String: Any]] { workout(snapshot)["exercises"] as? [[String: Any]] ?? [] }
        func settled(_ predicate: ([String: Any]) -> Bool) async throws -> [String: Any] {
            var last = try await snapshot()
            for _ in 0..<50 {
                if predicate(last) { return last }
                try await Task.sleep(for: .milliseconds(200)); last = try await snapshot()
            }
            XCTFail("界面操作没有按预期保存到隔离资料。"); return last
        }
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func top() {
            // A cached isHittable result can include a header covered by the navigation bar.
            scrollContent(in: app, down: true)
            for _ in 0..<7 {
                let marker = app.staticTexts["workoutSummary"].exists ? app.staticTexts["workoutSummary"] : app.buttons["openProgramLibrary"]
                let viewport = contentFrame(in: app)
                if safelyHittable(marker, in: app), marker.frame.maxY < viewport.minY + 150 { return }
                scrollContent(in: app, down: true)
            }
        }
        func noAgentControls() {
            for identifier in ["askAgent", "askWorkout", "openWorkoutCoach", "askSet1", "trainingCoachPrompt", "sendTrainingCoach", "askMeal", "askPage", "askReplacementCoach", "modelPicker", "submitTask"] {
                XCTAssertFalse(app.descendants(matching: .any).matching(identifier: identifier).firstMatch.exists, "仍显示 Agent 控件：" + identifier)
            }
            XCTAssertFalse(app.buttons["sendCollaboration"].exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "collaborationPrompt").firstMatch.exists)
            if app.buttons["finishWorkout"].firstMatch.exists {
                XCTAssertTrue(app.buttons["finishWorkout"].firstMatch.isEnabled)
            }
            XCTAssertFalse(app.navigationBars["Personal Agent"].exists)
        }
        func gone(_ element: XCUIElement) async throws {
            for _ in 0..<20 { if !element.exists { return }; try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertFalse(element.exists, "再次点同一动作入口没有收起。")
        }
        func record(_ number: Int) {
            let button = app.buttons["recordPlanExercise\(number)"]
            if !button.exists { let header = app.buttons["openPlanExercise\(number)"]; reveal(header, in: app); header.tap() }
            reveal(button, in: app); button.tap()
            XCTAssertTrue(app.staticTexts["activeTrainingSet"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts.matching(identifier: "activeTrainingSet").count, 1)
            noAgentControls()
        }
        func openSet(_ id: String, number: Int) {
            top(); let header = app.buttons["setHeader_" + id]; reveal(header, in: app)
            if header.value as? String != "展开" { header.tap() }
            XCTAssertEqual(app.staticTexts.matching(identifier: "activeTrainingSet").count, 1)
            XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 \(number) 组"))
        }
        func completedCount(_ snapshot: [String: Any]) -> Int { exercises(snapshot).flatMap { $0["sets"] as? [[String: Any]] ?? [] }.filter { $0["completed"] as? Bool == true }.count }
        // A single main training action and four tabs make the entry path unambiguous.
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.tabBars.buttons.count, 4)
        for name in ["训练", "饮食", "Personal Agent", "我的"] { XCTAssertTrue(app.tabBars.buttons[name].exists) }
        XCTAssertFalse(app.tabBars.buttons["今天"].exists); XCTAssertFalse(app.tabBars.buttons["工作区"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "workoutFromPlan").count, 1)
        XCTAssertFalse(app.buttons["workoutFromPlanBottom"].exists)
        noAgentControls(); capture("01 三栏导航与单一训练入口")
        let source = try await snapshot(), programBefore = try XCTUnwrap(source["program"] as? [String: Any])
        XCTAssertEqual(source["workoutCount"] as? Int, 0)
        let first = app.buttons["openPlanExercise1"], second = app.buttons["openPlanExercise2"]
        let chestDemo = app.descendants(matching: .any).matching(identifier: "exerciseDemo_machine-chest-press").firstMatch
        reveal(first, in: app); first.tap(); XCTAssertTrue(chestDemo.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["recordPlanExercise1"].exists)
        reveal(first, in: app); first.tap(); try await gone(chestDemo)
        XCTAssertFalse(app.buttons["recordPlanExercise1"].exists)
        first.tap(); XCTAssertTrue(chestDemo.waitForExistence(timeout: 4))
        reveal(second, in: app); second.tap()
        let plankDemo = app.descendants(matching: .any).matching(identifier: "exerciseDemo_plank").firstMatch
        XCTAssertTrue(plankDemo.waitForExistence(timeout: 4)); try await gone(chestDemo)
        XCTAssertTrue(app.buttons["recordPlanExercise2"].exists); XCTAssertFalse(app.buttons["recordPlanExercise1"].exists)
        let expanded = try await snapshot()
        XCTAssertEqual(expanded["workoutCount"] as? Int, 0, "只查看动作误创建训练。")
        XCTAssertEqual((expanded["tasks"] as? [[String: Any]])?.count, 0)
        capture("02 同入口收起，切换动作只展开一个")
        record(2)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("平板支撑"))
        let untouchedDraft = try await snapshot()
        XCTAssertEqual(untouchedDraft["workoutCount"] as? Int, 0, "只打开动作草稿误创建训练。")
        openSetForEntry(1, in: app)
        reveal(app.textFields["时间"].firstMatch, in: app); replace(app.textFields["时间"].firstMatch, with: "35")
        app.buttons["完成输入"].tap()
        var saved = try await settled { exercises($0).count == 2 }
        let workoutID = try XCTUnwrap((saved["currentWorkout"] as? [String: Any])?["id"] as? String)
        XCTAssertEqual(saved["workoutCount"] as? Int, 1)
        let strengthID = try XCTUnwrap(exercises(saved)[0]["id"] as? String)
        let firstSetID = try XCTUnwrap((exercises(saved)[0]["sets"] as? [[String: Any]])?.first?["id"] as? String)
        chooseExertion(0, in: app)
        XCTAssertTrue(app.staticTexts["exertionValue1"].firstMatch.label.contains("0 / 10"))
        reveal(app.buttons["clearExertion1"].firstMatch, in: app); app.buttons["clearExertion1"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["exertionValue1"].firstMatch.label, "待记录")
        chooseExertion(0, in: app)
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app); app.buttons["completeSet1"].firstMatch.tap()
        let celebration = app.descendants(matching: .any).matching(identifier: "setCelebration").firstMatch
        XCTAssertTrue(celebration.waitForExistence(timeout: 1.5))
        capture("03 直接记录第二动作与完成庆祝")
        saved = try await settled { completedCount($0) == 1 }
        let plankSet = try XCTUnwrap((exercises(saved).last?["sets"] as? [[String: Any]])?.first)
        XCTAssertEqual(plankSet["durationSeconds"] as? Int, 35); XCTAssertEqual(plankSet["exertion"] as? Int, 0)
        XCTAssertTrue((exercises(saved)[0]["sets"] as? [[String: Any]] ?? []).allSatisfy { $0["completed"] as? Bool == false })
        // 平板支撑是最后一个动作；做完后自动回到还没开始的坐姿推胸。
        let backToChest = app.staticTexts.matching(NSPredicate(format: "identifier == 'activeTrainingSet' AND label CONTAINS %@", "坐姿推胸")).firstMatch
        XCTAssertTrue(backToChest.waitForExistence(timeout: 3), "做完最后一个动作后没有回到未完成的动作。")
        app.buttons["saveWorkout"].tap()
        XCTAssertTrue(app.buttons["workoutFromPlan"].waitForExistence(timeout: 5))
        top(); record(1)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("坐姿推胸"))
        saved = try await snapshot(); XCTAssertEqual((saved["currentWorkout"] as? [String: Any])?["id"] as? String, workoutID)
        openSetForEntry(1, in: app)
        reveal(app.textFields["重量"].firstMatch, in: app); replace(app.textFields["重量"].firstMatch, with: "42.5")
        replace(app.textFields["次数"].firstMatch, with: "9"); app.buttons["完成输入"].tap()
        chooseExertion(5, in: app)
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app); app.buttons["completeSet1"].firstMatch.tap()
        saved = try await settled { completedCount($0) == 2 }
        let completedStrength = try XCTUnwrap((exercises(saved)[0]["sets"] as? [[String: Any]])?.first)
        reveal(app.buttons["addTrainingSet_" + strengthID], in: app); app.buttons["addTrainingSet_" + strengthID].tap()
        saved = try await settled { (exercises($0)[0]["sets"] as? [[String: Any]])?.count == 4 }
        let fourth = try XCTUnwrap((exercises(saved)[0]["sets"] as? [[String: Any]])?.last)
        let fourthID = try XCTUnwrap(fourth["id"] as? String)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 4 组"))
        for field in ["weightKg", "reps", "exertion", "notes", "firstCompletedAt"] { XCTAssertNil(fourth[field]) }
        app.buttons["saveWorkout"].tap(); top(); record(1); openSet(fourthID, number: 4)
        openSetForEntry(4, in: app)
        XCTAssertEqual(app.staticTexts["exertionValue4"].label, "待记录")
        saved = try await snapshot()
        XCTAssertEqual((saved["currentWorkout"] as? [String: Any])?["id"] as? String, workoutID)
        XCTAssertEqual((exercises(saved)[0]["sets"] as? [[String: Any]])?.count, 4)
        XCTAssertEqual((exercises(saved)[0]["sets"] as? [[String: Any]])?.first as NSDictionary?, completedStrength as NSDictionary)
        // Workout demonstrations follow the same repeat-tap-to-close rule.
        top(); let showDemo = app.buttons["showWorkoutDemo_" + strengthID]; reveal(showDemo, in: app); showDemo.tap()
        XCTAssertTrue(chestDemo.waitForExistence(timeout: 4)); reveal(showDemo, in: app); showDemo.tap(); try await gone(chestDemo)
        capture("04 第四组持久保存，动作示意可收起")
        openSet(firstSetID, number: 1)
        top(); let options = app.buttons["setOptions_" + strengthID]; reveal(options, in: app); options.tap()
        let replacementButton = app.buttons["replaceExercise"].firstMatch
        XCTAssertTrue(replacementButton.waitForExistence(timeout: 4)); replacementButton.tap()
        XCTAssertTrue(app.buttons["exercise_dumbbell-bench-press"].waitForExistence(timeout: 5))
        noAgentControls(); capture("05 直接选择本地替换器械")
        app.buttons["exercise_dumbbell-bench-press"].tap()
        XCTAssertTrue(app.buttons["confirmReplacement"].waitForExistence(timeout: 4)); app.buttons["confirmReplacement"].tap()
        saved = try await settled { exercises($0).contains { $0["catalogID"] as? String == "dumbbell-bench-press" } }
        let original = try XCTUnwrap(exercises(saved).first { $0["catalogID"] as? String == "machine-chest-press" })
        let retained = try XCTUnwrap((original["sets"] as? [[String: Any]])?.first)
        XCTAssertEqual(retained as NSDictionary, completedStrength as NSDictionary)
        XCTAssertEqual((original["sets"] as? [[String: Any]])?.count, 1)
        let replacement = try XCTUnwrap(exercises(saved).first { $0["catalogID"] as? String == "dumbbell-bench-press" })
        XCTAssertEqual((replacement["sets"] as? [[String: Any]])?.count, 3)
        XCTAssertNil((replacement["targets"] as? [String: Any])?["weightKg"])
        XCTAssertEqual(saved["workoutCount"] as? Int, 1); XCTAssertEqual((saved["tasks"] as? [[String: Any]])?.count, 0)
        let savedProgramData = try XCTUnwrap((saved["program"] as? [String: Any])?["data"] as? [String: Any])
        let originalProgramData = try XCTUnwrap(programBefore["data"] as? [String: Any])
        XCTAssertEqual(savedProgramData as NSDictionary, originalProgramData as NSDictionary)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("哑铃卧推"))
        // Finishing is explicit and never converts remaining planned sets to actual completed data.
        XCTAssertTrue(app.buttons["finishWorkout"].isHittable); app.buttons["finishWorkout"].tap()
        XCTAssertTrue(app.buttons["confirmFinishWorkout"].firstMatch.waitForExistence(timeout: 4)); app.buttons["confirmFinishWorkout"].firstMatch.tap()
        dismissWorkoutSummary(in: app)
        saved = try await settled { workout($0)["status"] as? String == "completed" }
        XCTAssertTrue(app.buttons["openProgramLibrary"].waitForExistence(timeout: 5), "结束训练没有返回训练页。")
        XCTAssertFalse(app.staticTexts["workoutSummary"].exists)
        XCTAssertEqual(completedCount(saved), 2)
        XCTAssertTrue((exercises(saved).first { $0["catalogID"] as? String == "dumbbell-bench-press" }?["sets"] as? [[String: Any]] ?? []).allSatisfy { $0["completed"] as? Bool == false && $0["weightKg"] == nil && $0["reps"] == nil })
        openRecords(app, "训练")
        saved = try await snapshot()
        let versionBeforeViewing = try XCTUnwrap((saved["currentWorkout"] as? [String: Any])?["version"] as? Int)
        let recordedWorkout = app.buttons["record_" + workoutID]; reveal(recordedWorkout, in: app); recordedWorkout.tap()
        openReviewEditor(in: app)
        XCTAssertTrue(app.buttons["saveWorkout"].waitForExistence(timeout: 5)); noAgentControls()
        openSet(firstSetID, number: 1)
        reveal(app.textFields["重量"].firstMatch, in: app)
        XCTAssertEqual(app.textFields["重量"].firstMatch.value as? String, "42.5"); XCTAssertEqual(app.textFields["次数"].firstMatch.value as? String, "9")
        app.buttons["saveWorkout"].tap(); leaveWorkoutReview(in: app)
        XCTAssertTrue(app.segmentedControls["recordFilter"].waitForExistence(timeout: 5)); capture("06 结束训练返回，记录页可重新查看")
        try await Task.sleep(for: .seconds(2)); saved = try await snapshot()
        XCTAssertEqual((saved["currentWorkout"] as? [String: Any])?["version"] as? Int, versionBeforeViewing, "只查看训练并返回误生成修改版本。")
        // Entering and leaving an empty free workout must not create a zero-set record.
        app.tabBars.buttons["训练"].tap(); app.buttons["trainingOptions"].tap()
        XCTAssertTrue(app.buttons["自由训练"].firstMatch.waitForExistence(timeout: 4)); app.buttons["自由训练"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saveWorkout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: 5)); XCTAssertFalse(app.buttons["finishWorkout"].isEnabled, "没有动作或组时不应允许结束训练。")
        app.buttons["saveWorkout"].tap(); XCTAssertTrue(app.buttons["openProgramLibrary"].waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(2)); saved = try await snapshot()
        XCTAssertEqual(saved["workoutCount"] as? Int, 1, "空自由训练返回后留下了新记录。")
        app.tabBars.buttons["饮食"].tap(); noAgentControls()
        XCTAssertTrue(app.buttons["newMeal"].waitForExistence(timeout: 5)); app.buttons["newMeal"].tap()
        XCTAssertTrue(app.textFields["mealTitle"].waitForExistence(timeout: 5)); noAgentControls()
        XCTAssertFalse(app.segmentedControls["mealStatus"].exists, "补充信息应默认收起。")
        app.buttons["saveMeal"].tap()
        let emptyMealError = app.alerts["无法保存"].firstMatch
        XCTAssertTrue(emptyMealError.waitForExistence(timeout: 4))
        XCTAssertTrue(emptyMealError.staticTexts["先填写食物、添加照片或写备注，再保存这一餐。"].exists)
        saved = try await snapshot(); XCTAssertEqual((saved["meals"] as? [[String: Any]])?.count, 0, "纯空饮食记录误保存。")
        emptyMealError.buttons["知道了"].firstMatch.tap()
        XCTAssertTrue(app.textFields["mealTitle"].waitForExistence(timeout: 5), "空饮食保存失败后不应退出编辑。")
        XCTAssertTrue(app.textFields["foodName"].firstMatch.exists, "保存失败应保留原输入行。")
        replace(app.textFields["mealTitle"], with: "简化动线测试餐")
        reveal(app.textFields["foodName"].firstMatch, in: app); replace(app.textFields["foodName"].firstMatch, with: "测试米饭")
        replace(app.textFields["foodQuantity"].firstMatch, with: "一碗"); app.buttons["saveMeal"].tap()
        saved = try await settled { ($0["meals"] as? [[String: Any]])?.count == 1 }
        let mealID = try XCTUnwrap((saved["meals"] as? [[String: Any]])?.first?["id"] as? String)
        XCTAssertTrue(app.staticTexts["简化动线测试餐"].firstMatch.waitForExistence(timeout: 5))
        openRecords(app, "饮食")
        reveal(app.buttons["record_" + mealID], in: app); app.buttons["record_" + mealID].tap()
        XCTAssertTrue(app.textFields["mealTitle"].waitForExistence(timeout: 5)); XCTAssertEqual(app.textFields["mealTitle"].value as? String, "简化动线测试餐")
        XCTAssertFalse(app.segmentedControls["mealStatus"].exists)
        let details = app.buttons["mealDetailsToggle"]; reveal(details, in: app); details.tap()
        XCTAssertTrue(app.segmentedControls["mealStatus"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.segmentedControls["mealStatus"].buttons["已吃"].isSelected); noAgentControls()
        reveal(details, in: app); details.tap(); try await gone(app.segmentedControls["mealStatus"])
        app.buttons["saveMeal"].tap(); openRecords(app, "笔记"); noAgentControls()
        capture("07 饮食记录与统一记录入口")
        saved = try await snapshot(); XCTAssertEqual((saved["tasks"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(saved["workoutCount"] as? Int, 1)
        app.terminate()
    }
    /// Read-only cached-fixture checks. The runner enables large text and Reduce Motion before launch.
    @MainActor func testSimpleTrainingAccessibility() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableCloudMigration", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch()
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func noAgentControls() {
            for identifier in ["askAgent", "askWorkout", "openWorkoutCoach", "askSet1", "trainingCoachPrompt", "sendTrainingCoach", "askMeal", "askPage", "askReplacementCoach", "modelPicker", "submitTask"] {
                XCTAssertFalse(app.descendants(matching: .any).matching(identifier: identifier).firstMatch.exists)
            }
            XCTAssertFalse(app.buttons["sendCollaboration"].exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "collaborationPrompt").firstMatch.exists)
            if app.buttons["finishWorkout"].firstMatch.exists {
                XCTAssertTrue(app.buttons["finishWorkout"].firstMatch.isEnabled)
            }
        }
        func gone(_ element: XCUIElement) async throws {
            for _ in 0..<20 { if !element.exists { return }; try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertFalse(element.exists)
        }
        app.tabBars.buttons["训练"].tap()
        try XCTSkipIf(!app.buttons["trainingDayOverview"].waitForExistence(timeout: 8), "先完成 --simple-ui 隔离资料流程。")
        XCTAssertEqual(app.tabBars.buttons.count, 4)
        choosePlanDay("胸部", in: app)
        let header = app.buttons["openPlanExercise1"]
        let demo = app.descendants(matching: .any).matching(identifier: "exerciseDemo_machine-chest-press").firstMatch
        for _ in 0..<2 {
            reveal(header, in: app); header.tap(); XCTAssertTrue(demo.waitForExistence(timeout: 4))
            noAgentControls()
            reveal(header, in: app); header.tap(); try await gone(demo)
        }
        reveal(header, in: app); header.tap(); XCTAssertTrue(demo.waitForExistence(timeout: 4))
        let poses = app.segmentedControls["exercisePoseSelector"]
        XCTAssertTrue(poses.waitForExistence(timeout: 4), "减少动态效果开启时应提供手动姿势。")
        XCTAssertFalse(app.buttons["toggleExerciseDemo"].exists, "减少动态效果开启时不应自动播放动作。")
        reveal(poses, in: app); poses.buttons["结束姿势"].firstMatch.tap()
        XCTAssertEqual(demo.value as? String, "姿势 2")
        try await Task.sleep(for: .milliseconds(700)); XCTAssertEqual(demo.value as? String, "姿势 2")
        poses.buttons["起始姿势"].firstMatch.tap(); XCTAssertEqual(demo.value as? String, "姿势 1")
        capture("无障碍 01 较大文字与静态 SVG 姿势切换")
        reveal(header, in: app); header.tap(); try await gone(demo)
        // Opening a historical workout is read-only. Restore the only draft change before returning.
        openRecords(app, "训练")
        let savedWorkout = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "record_", "胸部与核心")).firstMatch
        try XCTSkipIf(!savedWorkout.waitForExistence(timeout: 5), "隔离流程尚未保存训练资料。")
        reveal(savedWorkout, in: app); savedWorkout.tap()
        openReviewEditor(in: app)
        XCTAssertTrue(app.buttons["saveWorkout"].waitForExistence(timeout: 5))
        let active = app.staticTexts["activeTrainingSet"]
        reveal(active, in: app); XCTAssertTrue(active.label.contains("哑铃卧推"))
        openSetForEntry(1, in: app)
        let exertion = app.staticTexts["exertionValue1"].firstMatch
        reveal(exertion, in: app); XCTAssertEqual(exertion.label, "待记录")
        for value in [0, 5, 10] {
            let dial = exertionDial(1, in: app)
            reveal(dial, in: app)
            XCTAssertGreaterThanOrEqual(dial.frame.width, 48)
            XCTAssertGreaterThanOrEqual(dial.frame.height, 48)
            chooseExertion(value, in: app); XCTAssertTrue(exertion.label.contains("\(value) / 10"))
        }
        capture("无障碍 02 当前组大号数字按钮")
        let clear = app.buttons["clearExertion1"].firstMatch; reveal(clear, in: app); clear.tap()
        XCTAssertEqual(exertion.label, "待记录")
        noAgentControls(); app.buttons["saveWorkout"].tap()
        leaveWorkoutReview(in: app)
        XCTAssertTrue(app.segmentedControls["recordFilter"].waitForExistence(timeout: 5))
        app.tabBars.buttons["饮食"].tap(); noAgentControls()
        let meal = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal_")).firstMatch
        try XCTSkipIf(!meal.waitForExistence(timeout: 5), "隔离流程尚未保存饮食资料。")
        reveal(meal, in: app); meal.tap()
        XCTAssertTrue(app.textFields["mealTitle"].waitForExistence(timeout: 5))
        let details = app.buttons["mealDetailsToggle"]
        for _ in 0..<2 {
            reveal(details, in: app); details.tap()
            let detailsHeading = app.staticTexts["时间与状态"].firstMatch
            XCTAssertTrue(detailsHeading.waitForExistence(timeout: 4))
            noAgentControls(); reveal(details, in: app); details.tap()
            try await gone(detailsHeading)
        }
        capture("无障碍 03 饮食补充信息可反复开合")
        // Native back performs no save; all dietary values were untouched.
        let back = app.navigationBars["饮食记录"].buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 4)); XCTAssertTrue(back.isHittable); back.tap()
        XCTAssertTrue(app.buttons["newMeal"].waitForExistence(timeout: 5))
        app.terminate()
    }
    @MainActor func testSetEditingInteractions() async throws {
        struct Connection: Decodable { var baseURL: String, code: String, triggerToken: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableCloudMigration", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        func request(_ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.baseURL + path)))
            request.setValue("Bearer " + config.triggerToken, forHTTPHeaderField: "Authorization")
            if let body { request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data,response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        func snapshot() async throws -> [String: Any] { try await request("/validation/training-snapshot") }
        func data(_ snapshot: [String: Any]) -> [String: Any] { (snapshot["currentWorkout"] as? [String: Any])?["data"] as? [String: Any] ?? [:] }
        func sets(_ snapshot: [String: Any]) -> [[String: Any]] { ((data(snapshot)["exercises"] as? [[String: Any]])?.first?["sets"] as? [[String: Any]]) ?? [] }
        func settled(_ predicate: ([String: Any]) -> Bool) async throws -> [String: Any] {
            var last = try await snapshot()
            for _ in 0..<40 { if predicate(last) { return last }; try await Task.sleep(for: .milliseconds(250)); last = try await snapshot() }
            XCTFail("训练记录没有按预期保存。"); return last
        }
        func top() { for _ in 0..<7 { if app.staticTexts["workoutSummary"].isHittable { return }; app.swipeDown() } }
        func open(_ id: String, number: Int) {
            top(); let header = app.buttons["setHeader_" + id]; reveal(header, in: app)
            if header.value as? String != "展开" { header.tap() }
            XCTAssertEqual(app.staticTexts.matching(identifier: "activeTrainingSet").count, 1)
            XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 \(number) 组"))
            XCTAssertTrue(app.buttons["saveWorkout"].exists)
        }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name=name; image.lifetime = .keepAlways; add(image) }
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["workoutFromPlan"].firstMatch.waitForExistence(timeout: 20)); app.buttons["workoutFromPlan"].firstMatch.tap()
        confirmPlannedStart(in: app)
        XCTAssertTrue(app.staticTexts["workoutSummary"].waitForExistence(timeout: 8))
        reveal(app.buttons["startPlannedWorkout"], in: app); app.buttons["startPlannedWorkout"].tap()
        var saved = try await settled { sets($0).count == 3 }
        let workoutID = try XCTUnwrap((saved["currentWorkout"] as? [String: Any])?["id"] as? String)
        let exerciseID = try XCTUnwrap((data(saved)["exercises"] as? [[String: Any]])?.first?["id"] as? String)
        let ids = try sets(saved).map { try XCTUnwrap($0["id"] as? String) }
        let inputs: [(String,String,Int)] = [("40","9",0),("42.5","8",5),("45","7",10)]
        for index in 0..<3 {
            open(ids[index], number: index+1)
            openSetForEntry(index + 1, in: app)
            reveal(app.textFields["重量"].firstMatch, in: app); replace(app.textFields["重量"].firstMatch, with: inputs[index].0)
            replace(app.textFields["次数"].firstMatch, with: inputs[index].1); app.buttons["完成输入"].tap()
            let number = index+1, value = inputs[index].2
            let dial = exertionDial(number, in: app)
            reveal(dial, in: app); XCTAssertGreaterThanOrEqual(dial.frame.height, 48); XCTAssertGreaterThanOrEqual(dial.frame.width, 48)
            chooseExertion(value, number: number, in: app)
            XCTAssertTrue(app.staticTexts["exertionValue\(number)"].label.contains("\(value) / 10"))
            if index == 0 {
                for value in [5,10,0] { chooseExertion(value, in: app); XCTAssertTrue(app.staticTexts["exertionValue1"].label.contains("\(value) / 10")) }
                let clear = app.buttons["clearExertion1"]; reveal(clear,in:app); clear.tap(); XCTAssertEqual(app.staticTexts["exertionValue1"].label,"待记录")
                chooseExertion(0, in: app)
            }
            capture("点选指数与独立编辑：第\(number)组")
        }
        for index in [0,1,2,1,0] {
            open(ids[index], number:index+1)
            openSetForEntry(index + 1, in: app)
            reveal(app.textFields["重量"].firstMatch,in:app)
            XCTAssertEqual(app.textFields["重量"].firstMatch.value as? String,inputs[index].0)
            XCTAssertEqual(app.textFields["次数"].firstMatch.value as? String,inputs[index].1)
            XCTAssertTrue(app.staticTexts["exertionValue\(index+1)"].label.contains("\(inputs[index].2) / 10"))
        }
        let addButton = app.buttons["addTrainingSet_"+exerciseID]; reveal(addButton,in:app); addButton.tap()
        saved = try await settled { sets($0).count == 4 }
        let fourthID = try XCTUnwrap(sets(saved).last?["id"] as? String)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 4 组"))
        let blank = sets(saved)[3]; XCTAssertEqual(blank["completed"] as? Bool,false)
        for field in ["weightKg","reps","exertion","notes","firstCompletedAt"] { XCTAssertNil(blank[field],"第四组误复制了实际数据。") }
        for i in 0..<3 {
            XCTAssertEqual(sets(saved)[i]["weightKg"] as? Double,Double(inputs[i].0))
            XCTAssertEqual(sets(saved)[i]["reps"] as? Int,Int(inputs[i].1))
            XCTAssertEqual(sets(saved)[i]["exertion"] as? Int,inputs[i].2)
        }
        capture("三组未完成时增加第四组")
        // Saving and a remote synchronization must retain the current stable group.
        app.buttons["saveWorkout"].tap(); app.buttons["workoutFromPlan"].firstMatch.tap()
        open(fourthID,number:4)
        _ = try await request("/validation/refresh-workout",body:["id":workoutID])
        saved = try await settled { data($0)["notes"] as? String == "同步刷新验证" }
        try await Task.sleep(for: .seconds(2))
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 4 组"))
        // Remove only the blank tail through the secondary menu.
        top(); reveal(app.buttons["setOptions_"+exerciseID],in:app); app.buttons["setOptions_"+exerciseID].tap()
        app.buttons["减少一组"].tap(); saved = try await settled { sets($0).count == 3 }
        for i in 0..<3 {
            open(ids[i],number:i+1); openSetForEntry(i + 1, in: app); reveal(app.buttons["completeSet\(i+1)"],in:app); app.buttons["completeSet\(i+1)"].tap()
            let next = app.staticTexts.matching(NSPredicate(format: "identifier == 'activeTrainingSet' AND label CONTAINS %@", "第 \(min(i+2, 3)) 组")).firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 3), "完成一组后没有自动展开下一组。")
        }
        saved = try await settled { data($0)["status"] as? String == "completed" }
        let before = sets(saved)
        reveal(addButton,in:app); addButton.tap()
        saved = try await settled { sets($0).count == 4 && data($0)["status"] as? String == "in_progress" }
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 4 组"))
        XCTAssertEqual(sets(saved).filter { $0["completed"] as? Bool == true }.count,3)
        for i in 0..<3 { XCTAssertEqual(sets(saved)[i] as NSDictionary,before[i] as NSDictionary) }
        let page = (saved["program"] as? [String: Any])?["data"] as? [String: Any]
        let days = (page?["trainingProgram"] as? [String: Any])?["days"] as? [[String: Any]]
        XCTAssertEqual((((days?.first?["template"] as? [String: Any])?["exercises"] as? [[String: Any]])?.first?["setCount"] as? Int),3)
        capture("三组完成后继续加练，恢复进行中")
        let newFourthID = try XCTUnwrap(sets(saved).last?["id"] as? String)
        app.buttons["saveWorkout"].tap()
        // Completed days remain resumable after adding a new incomplete group.
        choosePlanDay("胸部", in: app); app.buttons["workoutFromPlan"].firstMatch.tap()
        open(newFourthID,number:4); XCTAssertEqual(app.staticTexts["exertionValue4"].label,"待记录")
        app.terminate()
    }
    @MainActor func testTrainingExperience() async throws {
        try XCTSkipIf(true, "历史 Agent 界面已移除；当前简化流程使用 testSimpleTrainingFlow 验证。")
        struct Connection: Decodable { var baseURL: String, code: String, triggerToken: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: url))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func snapshot() async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.baseURL + "/validation/training-snapshot")))
            request.setValue("Bearer " + config.triggerToken, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        func currentWorkout(_ snapshot: [String: Any]) -> [String: Any]? { (snapshot["currentWorkout"] as? [String: Any])?["data"] as? [String: Any] }
        func programFirst(_ snapshot: [String: Any]) -> String? {
            let data = (snapshot["program"] as? [String: Any])?["data"] as? [String: Any]
            let days = (data?["trainingProgram"] as? [String: Any])?["days"] as? [[String: Any]]
            return ((days?.first?["template"] as? [String: Any])?["exercises"] as? [[String: Any]])?.first?["catalogID"] as? String
        }
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["五分化 · 体验测试"].exists)
        XCTAssertTrue(app.staticTexts["planExerciseName1"].isHittable, "第一屏必须看到具体动作。")
        XCTAssertTrue(app.buttons["workoutFromPlan"].firstMatch.isHittable)
        capture("01 紧凑首页与五分化训练日")
        choosePlanDay("手臂", in: app)
        XCTAssertEqual(app.staticTexts["trainingPlanTitle"].firstMatch.label, "手臂")
        capture("02 第五训练日")
        choosePlanDay("胸部", in: app)
        // Tapping any plan action enters its own actual record without another training.
        reveal(app.buttons["openPlanExercise2"], in: app); app.buttons["openPlanExercise2"].tap()
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("平板支撑"))
        capture("直接进入计划第二个动作")
        app.buttons["saveWorkout"].tap()
        for _ in 0..<4 { if app.buttons["playPlanExercise1"].isHittable { break }; app.swipeDown() }
        app.buttons["playPlanExercise1"].tap()
        XCTAssertTrue(app.buttons["toggleExerciseDemo"].waitForExistence(timeout: 4))
        let visuals = app.descendants(matching: .any).matching(identifier: "exerciseDemo_machine-chest-press")
        var frames: Set<String> = []
        XCTAssertTrue(visuals.firstMatch.waitForExistence(timeout: 4))
        for _ in 0..<5 {
            if let value = visuals.firstMatch.value as? String { frames.insert(value); print("DEMO_FRAME " + value) }
            try await Task.sleep(for: .milliseconds(700))
        }
        XCTAssertGreaterThan(frames.count, 1, "动作分解图没有切换姿势。")
        capture("03 本地 SVG 连续动作")
        app.buttons["toggleExerciseDemo"].tap()
        let paused = app.descendants(matching: .any).matching(identifier: "exerciseDemo_machine-chest-press").firstMatch
        let pausedValue = paused.value as? String
        try await Task.sleep(for: .seconds(1)); XCTAssertEqual(paused.value as? String, pausedValue)
        app.buttons["toggleExerciseDemo"].tap()
        app.buttons["playPlanExercise1"].tap()
        app.buttons["openPlanExercise1"].tap()
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("坐姿推胸"))
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app)
        app.buttons["completeSet1"].firstMatch.tap()
        let celebration = app.descendants(matching: .any).matching(identifier: "setCelebration").firstMatch
        XCTAssertTrue(celebration.waitForExistence(timeout: 1.5), "成功完成一组没有出现庆祝。")
        capture("04 完成一组后的庆祝")
        var saved = try await snapshot()
        for _ in 0..<30 {
            let exercises = currentWorkout(saved)?["exercises"] as? [[String: Any]]
            if ((exercises?.first?["sets"] as? [[String: Any]])?.first?["completed"] as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(250)); saved = try await snapshot()
        }
        let initialID = (saved["currentWorkout"] as? [String: Any])?["id"] as? String
        XCTAssertEqual(programFirst(saved), "machine-chest-press")
        let beforeExercises = try XCTUnwrap(currentWorkout(saved)?["exercises"] as? [[String: Any]])
        let completed = try XCTUnwrap((beforeExercises[0]["sets"] as? [[String: Any]])?.first)
        XCTAssertEqual(completed["weightKg"] as? Double, 40)
        XCTAssertNotNil(completed["firstCompletedAt"])
        try await Task.sleep(for: .seconds(2.3))
        let setOne = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setHeader_")).firstMatch
        reveal(setOne, in: app); if setOne.value as? String != "展开" { setOne.tap() }
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app)
        app.buttons["completeSet1"].firstMatch.tap()
        app.buttons["completeSet1"].firstMatch.tap()
        XCTAssertFalse(celebration.exists, "取消后重新勾选不应重复庆祝。")
        reveal(app.buttons["askSet1"].firstMatch, in: app); app.buttons["askSet1"].firstMatch.tap()
        XCTAssertTrue(app.textFields["trainingCoachPrompt"].waitForExistence(timeout: 6) || app.textViews["trainingCoachPrompt"].exists)
        reveal(app.buttons["sendTrainingCoach"], in: app); app.buttons["sendTrainingCoach"].tap()
        XCTAssertTrue(app.staticTexts["trainingCoachResult"].waitForExistence(timeout: 220), "真实 Luna 反馈未回到训练页。")
        XCTAssertFalse(app.navigationBars["Personal Agent"].exists)
        capture("05 训练页中的真实教练反馈")
        reveal(app.buttons["replaceExercise"].firstMatch, in: app); app.buttons["replaceExercise"].firstMatch.tap()
        XCTAssertTrue(app.buttons["exercise_dumbbell-bench-press"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["askReplacementCoach"].exists)
        let tasksBeforeReplacement = (try await snapshot())["tasks"] as? [[String: Any]] ?? []
        capture("06 本地替代动作与器械")
        app.buttons["exercise_dumbbell-bench-press"].tap()
        XCTAssertTrue(app.buttons["confirmReplacement"].waitForExistence(timeout: 4)); app.buttons["confirmReplacement"].tap()
        try await Task.sleep(for: .seconds(2))
        saved = try await snapshot()
        var after = try XCTUnwrap(currentWorkout(saved)?["exercises"] as? [[String: Any]])
        XCTAssertEqual((saved["tasks"] as? [[String: Any]])?.count, tasksBeforeReplacement.count, "换器械不应发起模型任务。")
        XCTAssertEqual(saved["workoutCount"] as? Int, 1, "点击不同计划动作不应重复创建训练。")
        XCTAssertEqual(after[0]["catalogID"] as? String, "machine-chest-press")
        XCTAssertEqual((after[0]["sets"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(after[1]["catalogID"] as? String, "dumbbell-bench-press")
        XCTAssertEqual((after[1]["sets"] as? [[String: Any]])?.count, 2)
        XCTAssertNil((after[1]["targets"] as? [String: Any])?["weightKg"])
        XCTAssertEqual(programFirst(saved), "machine-chest-press", "临时替换改动了长期计划。")
        capture("07 保留已完成组，替换剩余组")
        app.buttons["saveWorkout"].tap()
        app.buttons["workoutFromPlan"].firstMatch.tap()
        XCTAssertTrue(app.textFields["workoutTitle"].waitForExistence(timeout: 6))
        XCTAssertFalse(celebration.exists, "重新打开不应重复庆祝。")
        saved = try await snapshot()
        XCTAssertEqual((saved["currentWorkout"] as? [String: Any])?["id"] as? String, initialID)
        reveal(app.buttons["rememberWorkoutChanges"], in: app); app.buttons["rememberWorkoutChanges"].tap()
        XCTAssertTrue(app.buttons["applyPermanentReplacement"].waitForExistence(timeout: 5))
        capture("08 明确选择以后也这样练")
        app.buttons["applyPermanentReplacement"].tap()
        try await Task.sleep(for: .seconds(2)); saved = try await snapshot()
        XCTAssertEqual(programFirst(saved), "dumbbell-bench-press")
        after = try XCTUnwrap(currentWorkout(saved)?["exercises"] as? [[String: Any]])
        XCTAssertEqual((after[0]["sets"] as? [[String: Any]])?.first?["weightKg"] as? Double, 40)
        app.buttons["saveWorkout"].tap()
        for _ in 0..<5 { app.swipeDown() }
        XCTAssertTrue(app.buttons["openProgramLibrary"].isHittable)
        app.buttons["openProgramLibrary"].tap()
        XCTAssertTrue(app.buttons["newTrainingProgram"].waitForExistence(timeout: 6))
        reveal(app.buttons["libraryPlan_historical"], in: app)
        app.buttons["libraryPlan_historical"].tap()
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["trainingPlanTitle"].firstMatch.label, "历史特殊计划 · 体验测试")
        capture("09 旧计划仍可临时使用")
        app.buttons["workoutFromPlan"].firstMatch.tap()
        XCTAssertTrue(app.textFields["workoutTitle"].waitForExistence(timeout: 5))
        app.buttons["saveWorkout"].tap()
        saved = try await snapshot()
        XCTAssertEqual(((saved["profile"] as? [String: Any])?["data"] as? [String: Any])?["activeTrainingProgramID"] as? String,"five-day")
        app.terminate()
    }
    func testSetEditingAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch(); app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["workoutFromPlan"].firstMatch.waitForExistence(timeout: 8)); app.buttons["workoutFromPlan"].firstMatch.tap()
        XCTAssertFalse(app.buttons["confirmStartWorkout"].exists, "继续训练不应再确认。")
        XCTAssertTrue(app.staticTexts["workoutSummary"].waitForExistence(timeout: 5))
        let intensity = exertionDial(4, in: app)
        reveal(intensity, in: app)
        XCTAssertGreaterThanOrEqual(intensity.frame.width, 48); XCTAssertGreaterThanOrEqual(intensity.frame.height, 48)
        XCTAssertTrue(app.staticTexts["activeTrainingSet"].label.contains("第 4 组"))
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "较大文字：第四组数字点选"; image.lifetime = .keepAlways; add(image)
        let addButton = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "addTrainingSet_")).firstMatch
        reveal(addButton, in: app); XCTAssertTrue(addButton.isHittable)
        let footer = XCTAttachment(screenshot: app.screenshot()); footer.name = "较大文字：加组入口"; footer.lifetime = .keepAlways; add(footer)
        app.terminate()
    }
    @MainActor func testVectorMotionControls() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch(); app.tabBars.buttons["训练"].tap()
        reveal(app.buttons["openPlanExercise1"], in: app); app.buttons["openPlanExercise1"].tap()
        let demo = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "exerciseDemo_")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        let first = demo.screenshot().pngRepresentation
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNotEqual(first, demo.screenshot().pngRepresentation, "SVG 图形本身没有连续运动。")
        reveal(app.buttons["toggleExerciseDemo"], in: app); app.buttons["toggleExerciseDemo"].tap()
        let paused = demo.screenshot().pngRepresentation
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(paused, demo.screenshot().pngRepresentation, "暂停后仍在运动。")
        app.buttons["toggleExerciseDemo"].tap()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNotEqual(paused, demo.screenshot().pngRepresentation, "继续播放无效。")
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "SVG 图形真实播放与暂停"; image.lifetime = .keepAlways; add(image)
        app.terminate()
    }
    @MainActor func testWorkoutExertionDialDragStepAndScroll() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bojiDisableSyncPolling", "-bojiDisableWorkoutActivity", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        app.tabBars.buttons["训练"].tap()
        app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        let add = app.buttons["addExercise"]; reveal(add, in: app); add.tap()
        app.buttons["bodyPart_legs"].tap()
        let exercise = app.buttons["exercise_leg-press"]; reveal(exercise, in: app); exercise.tap()
        let addSet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "addTrainingSet_")).firstMatch
        for _ in 0..<10 { reveal(addSet, in: app); addSet.tap() }
        let sets = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setHeader_"))
        XCTAssertGreaterThanOrEqual(sets.count, 11)
        let firstSet = sets.firstMatch
        reveal(firstSet, in: app); firstSet.tap()
        openSetForEntry(1, in: app)
        let reading = app.staticTexts["exertionValue1"]
        let dial = exertionDial(1, in: app)
        reveal(dial, in: app)
        XCTAssertEqual(reading.label, "待记录")
        chooseExertion(0, in: app)
        XCTAssertEqual(reading.label, "0 / 10")
        XCTAssertEqual(app.staticTexts["exertionStatus1"].label, "空气杠铃")
        let left = dial.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.48))
        let right = dial.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.77))
        left.press(forDuration: 0.06, thenDragTo: right)
        XCTAssertEqual(reading.label, "9 / 10")
        XCTAssertEqual(app.staticTexts["exertionStatus1"].label, "转速红线")
        app.buttons["exertionPlus1"].tap()
        XCTAssertEqual(reading.label, "10 / 10")
        XCTAssertEqual(app.staticTexts["exertionStatus1"].label, "灵魂出窍")
        app.buttons["exertionMinus1"].tap()
        XCTAssertEqual(reading.label, "9 / 10")
        let beforeScroll = dial.frame.minY
        let outside = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.86, dy: dial.frame.midY - app.frame.minY))
        outside.press(forDuration: 0.01, thenDragTo: outside.withOffset(CGVector(dx: 0, dy: -140)))
        let afterScroll = dial.frame.minY
        XCTAssertLessThan(afterScroll, beforeScroll - 12, app.debugDescription)
        let start = dial.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.44))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 1, dy: 76)))
        XCTAssertGreaterThan(dial.frame.minY, afterScroll + 12, "从表盘起手仍应能滚动整页。")
        reveal(dial, in: app)
        XCTAssertEqual(reading.label, "9 / 10", "垂直滑动不能改力竭值。")
        let clear = app.buttons["clearExertion1"]; reveal(clear, in: app); clear.tap()
        XCTAssertEqual(reading.label, "待记录")
        XCTAssertTrue(app.buttons["addSetNotes1"].exists)
    }

    @MainActor func testWorkoutWithoutWatch() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiHealthKitEnabled", "NO"]
        app.launch(); defer { app.terminate() }
        app.tabBars.buttons["训练"].tap()
        app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        reveal(app.buttons["addExercise"], in: app); app.buttons["addExercise"].tap()
        XCTAssertTrue(app.buttons["bodyPart_legs"].waitForExistence(timeout: 5)); app.buttons["bodyPart_legs"].tap()
        reveal(app.buttons["exercise_leg-press"], in: app); app.buttons["exercise_leg-press"].tap()
        XCTAssertTrue(app.buttons["retryWatchConnection"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["retryWatchConnection"].label.contains("开始并连接手表"))
        reveal(app.buttons["startPlannedWorkout"], in: app); app.buttons["startPlannedWorkout"].tap()
        XCTAssertTrue(app.staticTexts["workoutElapsed"].waitForExistence(timeout: 3))
        let before = app.staticTexts["workoutElapsed"].label
        try await Task.sleep(for: .seconds(2))
        XCTAssertNotEqual(before, app.staticTexts["workoutElapsed"].label)
        XCTAssertFalse(app.descendants(matching: .any)["workoutHeartRate"].exists)
        XCTAssertEqual(app.alerts.count, 0)
        let connectionStatus = app.descendants(matching: .any).matching(identifier: "watchConnectionStatus").firstMatch
        XCTAssertTrue(connectionStatus.waitForExistence(timeout: 3))
        XCTAssertTrue(connectionStatus.label.contains("尚未连接 Apple 健康"))
        XCTAssertTrue(app.buttons["retryWatchConnection"].exists)
        let diagnosticImage = XCTAttachment(screenshot: app.screenshot()); diagnosticImage.name = "Watch 未授权状态与连接入口"; diagnosticImage.lifetime = .keepAlways; add(diagnosticImage)
        app.buttons["finishWorkout"].tap()
        let finish = app.buttons["confirmFinishWorkout"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 3)); finish.tap()
        XCTAssertTrue(app.tabBars.buttons["训练"].waitForExistence(timeout: 5))
    }

    @MainActor private func launchWatchIntegrationPhone() throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOJI_WATCH_PAIR_UI"] == "1",
                          "仅在明确准备好的隔离 iPhone + Watch 模拟器上运行。")
        #else
        throw XCTSkip("真实设备授权与训练验收由用户执行。")
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiRestAlerts", "NO"]
        app.launch()
        return app
    }

    @MainActor private func authorizeWatchIntegrationPhone(_ app: XCUIApplication, reenable: Bool = false) async throws -> Bool {
        app.tabBars.buttons["我的"].tap(); app.buttons["settings"].tap()
        let health = app.switches["healthKitToggle"]
        reveal(health, in: app)
        func authorized() -> Bool { health.exists && health.value as? String == "1" }
        if reenable && authorized() {
            health.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertEqual(health.value as? String, "0", "关闭健康联动后开关应立即刷新。")
        }
        if !authorized() {
            // The accessibility frame includes the whole row; tap the actual switch.
            health.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let privacy = XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService")
            let table = privacy.tables.firstMatch
            let promptDeadline = Date().addingTimeInterval(30)
            while !authorized() && !table.exists && Date() < promptDeadline { try await Task.sleep(for: .milliseconds(500)) }
            if table.exists {
                for _ in 0..<5 {
                    let selectAll = privacy.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Select All' OR label == '全部打开' OR label == '打开所有类别'")).firstMatch
                    if selectAll.exists && selectAll.isHittable { selectAll.tap() }
                    for toggle in privacy.switches.allElementsBoundByIndex where toggle.isHittable && toggle.value as? String == "0" { toggle.tap() }
                    let allow = privacy.buttons["UIA.Health.Allow.Button"]
                    if allow.exists && allow.isEnabled && allow.isHittable {
                        allow.tap(); break
                    }
                    table.swipeUp()
                }
                // Current iOS asks separately how much history to expose. The
                // disposable simulator needs only recent and future test data.
                let history = privacy.staticTexts["Past 30 Days and Future Data"]
                if history.waitForExistence(timeout: 5) {
                    history.tap()
                    let confirm = privacy.buttons["Allow"]
                    if confirm.waitForExistence(timeout: 5) && confirm.isEnabled { confirm.tap() }
                }
            }
            let deadline = Date().addingTimeInterval(20)
            while !authorized() && Date() < deadline { try await Task.sleep(for: .milliseconds(500)) }
        }
        let completed = authorized()
        if !completed {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); image.name = "系统健康授权未完成"; image.lifetime = .keepAlways; add(image)
            print(XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService").debugDescription)
        }
        XCTAssertTrue(completed, "系统健康授权未完成；不能把本次运行报告为镜像通过。")
        if completed { app.navigationBars["设置"].buttons["完成"].tap() }
        return completed
    }

    /// Separate setup evidence; does not claim Watch pairing or mirroring.
    @MainActor func testWatchPhoneHealthAuthorization() async throws {
        let app = try launchWatchIntegrationPhone(); defer { app.terminate() }
        _ = try await authorizeWatchIntegrationPhone(app, reenable: true)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "隔离模拟器：手机健康授权结果"; image.lifetime = .keepAlways; add(image)
    }

    /// Opt-in integration on a disposable paired simulator, without a synthetic HR fixture.
    /// Run with TEST_RUNNER_BOJI_WATCH_PAIR_UI=1 after installing and authorizing the paired Watch app.
    @MainActor func testPairedWatchWorkout() async throws {
        let app = try launchWatchIntegrationPhone(); defer { app.terminate() }
        guard try await authorizeWatchIntegrationPhone(app) else { return }
        app.tabBars.buttons["训练"].tap()
        app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        reveal(app.buttons["addExercise"], in: app); app.buttons["addExercise"].tap()
        app.buttons["bodyPart_legs"].tap()
        reveal(app.buttons["exercise_leg-press"], in: app); app.buttons["exercise_leg-press"].tap()
        reveal(app.buttons["startPlannedWorkout"], in: app); app.buttons["startPlannedWorkout"].tap()
        XCTAssertTrue(app.staticTexts["workoutElapsed"].waitForExistence(timeout: 5))
        let rate = app.descendants(matching: .any).matching(identifier: "workoutHeartRate").firstMatch
        let mirrored = rate.waitForExistence(timeout: 60)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "配对模拟器：系统镜像接入结果"; image.lifetime = .keepAlways; add(image)
        // Finish the local record even when the integration assertion fails.
        app.buttons["finishWorkout"].tap()
        let finish = app.buttons["confirmFinishWorkout"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5)); finish.tap()
        XCTAssertTrue(app.tabBars.buttons["训练"].waitForExistence(timeout: 20))
        XCTAssertTrue(mirrored, "手机未收到系统镜像会话；未启用合成心率参数。")
    }

    /// Synthetic presentation only: no HKWorkoutSession, sensor or HealthKit save.
    @MainActor func testWatchHeartRatePresentation() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiHealthKitEnabled", "NO", "-bojiWatchHeartRateFixture"]
        app.launch(); defer { app.terminate() }
        app.tabBars.buttons["训练"].tap()
        app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        reveal(app.buttons["addExercise"], in: app); app.buttons["addExercise"].tap()
        XCTAssertTrue(app.buttons["bodyPart_legs"].waitForExistence(timeout: 5)); app.buttons["bodyPart_legs"].tap()
        reveal(app.buttons["exercise_leg-press"], in: app); app.buttons["exercise_leg-press"].tap()
        reveal(app.buttons["startPlannedWorkout"], in: app); app.buttons["startPlannedWorkout"].tap()
        let rate = app.descendants(matching: .any).matching(identifier: "workoutHeartRate").firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 2)); XCTAssertTrue(rate.label.contains("132"))
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "合成心率 132：训练计时条"; image.lifetime = .keepAlways; add(image)
        try await Task.sleep(for: .seconds(7))
        XCTAssertTrue(rate.label.contains("—"), "超过 30 秒的样本不能仍显示为实时心率。")
        XCTAssertTrue(app.staticTexts["watchWorkoutEnded"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["finishWorkout"].exists, "手表结束不能替用户结束手机记录。")
        XCTAssertTrue(app.staticTexts["workoutElapsed"].exists)
    }

    @MainActor func testRestAdjustmentExhaustion() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            // 可见时直接点按，避免四次减时之间发生额外滚动。
            if !id.hasPrefix("rest") || !button.isHittable { reveal(button, in: app) }
            XCTAssertTrue(button.waitForExistence(timeout: 6)); button.tap()
        }
        app.tabBars.buttons["训练"].tap(); app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        tap("addExercise"); tap("bodyPart_legs"); tap("exercise_leg-press")
        openSetForEntry(1, in: app)
        tap("completeSet1"); allowNotificationsIfAsked(); app.buttons["restChip"].tap()
        let quickPreset = app.buttons["restQuickPreset_120"]
        XCTAssertTrue(quickPreset.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(quickPreset.frame.height, 44)
        XCTAssertTrue(app.staticTexts["restRemaining"].exists)
        quickPreset.tap()
        app.buttons["restTrayToggle"].tap()
        XCTAssertTrue(quickPreset.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["restPreset"].isHittable)
        for id in ["restSubtract30", "restAdd30", "restSkip"] {
            let button = app.buttons[id]; XCTAssertGreaterThanOrEqual(button.frame.height, 44); XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        }
        for _ in 0..<4 { tap("restSubtract30") }
        XCTAssertTrue(app.buttons["restOverBanner"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["startSet2"].waitForExistence(timeout: 4))
        app.buttons["restChip"].tap()
        XCTAssertTrue(app.staticTexts["restOvertime"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["restSubtract30"].exists)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "Session 05 减至零沿用建议时间到提示"; image.lifetime = .keepAlways; add(image)
        tap("restSkip"); XCTAssertFalse(app.buttons["restChip"].exists)
    }

    @MainActor func testWorkoutInactivityAndTiming() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiSessionValidation"]
        app.launch(); defer { app.terminate() }
        func open(_ id: String) {
            app.tabBars.buttons["我的"].tap()
            let row = app.buttons["record_" + id]
            reveal(row, in: app); XCTAssertTrue(row.waitForExistence(timeout: 8)); row.tap()
            if app.buttons["workoutReviewOptions"].waitForExistence(timeout: 2) { openReviewEditor(in: app) }
        }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        open("validation-idle")
        let duration = app.descendants(matching: .any).matching(identifier: "workoutDuration").firstMatch
        XCTAssertTrue(duration.waitForExistence(timeout: 8)); XCTAssertTrue(duration.label.contains("1:00:00"), duration.label)
        XCTAssertEqual(app.buttons["finishWorkout"].label, "保存")
        XCTAssertFalse(app.buttons["restChip"].exists)
        capture("Session 01 一小时无操作按最后点击结算")
        let addSetButton = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'addTrainingSet_'" )).firstMatch
        reveal(addSetButton, in: app); addSetButton.tap()
        XCTAssertEqual(app.buttons["finishWorkout"].label, "保存", "补记历史训练不能重新启动计时。")
        XCTAssertFalse(app.staticTexts["workoutElapsed"].exists)
        app.buttons["saveWorkout"].tap(); leaveWorkoutReview(in: app)
        open("validation-active")
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: 8), "近期仍在操作的长训练不能自动结束。")
        XCTAssertTrue(app.staticTexts["workoutLastInteraction"].exists)
        app.buttons["finishWorkout"].tap()
        XCTAssertTrue(app.buttons["cancelFinishWorkout"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 1)
        capture("Session 确认结束居中单弹窗")
        app.buttons["cancelFinishWorkout"].firstMatch.tap()
        XCTAssertTrue(app.buttons["finishWorkout"].exists)
        app.buttons["finishWorkout"].tap()
        XCTAssertTrue(app.buttons["confirmFinishWorkout"].firstMatch.waitForExistence(timeout: 5)); app.buttons["confirmFinishWorkout"].firstMatch.tap()
        dismissWorkoutSummary(in: app)
        open("validation-active")
        XCTAssertTrue(duration.waitForExistence(timeout: 8)); XCTAssertTrue(duration.label.contains("1:59:30"), duration.label)
        capture("Session 02 手动结束也按最后动作时间计算")
        app.buttons["saveWorkout"].tap()
        app.terminate(); app.launch()
        open("validation-idle")
        XCTAssertTrue(duration.waitForExistence(timeout: 8)); XCTAssertTrue(duration.label.contains("1:00:00"))
    }

    @MainActor func testSetReplyAndManagement() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        openFreeWorkoutFixture(app, guide: true)
        defer { app.terminate() }
        func tap(_ key: String) {
            let b = app.buttons[key].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout: 6), key)
            if !b.isHittable { reveal(b, in: app) }
            b.tap()
        }
        tap("startSet1")
        let headers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setHeader_'"))
        let first = headers.firstMatch
        let firstID = first.identifier
        let secondID = headers.element(boundBy: 1).identifier
        let second = app.buttons[secondID]
        tap("completeSet1")
        let guide = app.buttons["skipSetReplyGuide"]
        XCTAssertTrue(guide.waitForExistence(timeout: 6))
        captureEditorial("01 右滑引导", in: app)
        XCTAssertTrue(guide.waitForNonExistence(timeout: 6))
        XCTAssertFalse(app.buttons["cancelWorkoutHelp"].exists)
        XCTAssertTrue(app.buttons["restSkip"].exists)
        let one = app.buttons[firstID]
        reveal(one, in: app)
        one.swipeLeft()
        XCTAssertFalse(app.buttons["confirmDeleteSet"].exists)
        XCTAssertFalse(app.buttons["cancelWorkoutHelp"].exists)
        one.swipeRight()
        let quote = app.descendants(matching: .any)["quotedTrainingSet"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 5))
        XCTAssertTrue(quote.label.contains("第 1 组") && quote.label.contains("已完成"), quote.label)
        captureEditorial("02 引用刚完成的组", in: app)
        XCTAssertTrue(app.buttons["agentOpen_muse"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["copyWorkoutHelp"].exists)
        tap("cancelWorkoutHelp")
        XCTAssertTrue(app.buttons["restSkip"].waitForExistence(timeout: 4))
        tap("restSkip")
        reveal(second, in: app)
        second.press(forDuration: 1)
        captureEditorial("03 长按单组", in: app)
        tap("askSetFromMenu")
        XCTAssertTrue(quote.waitForExistence(timeout: 5))
        XCTAssertTrue(quote.label.contains("第 2 组"), quote.label)
        tap("cancelWorkoutHelp")
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.press(forDuration: 1)
        tap("deleteSetFromMenu")
        XCTAssertTrue(app.buttons["confirmDeleteSet"].firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["取消"].firstMatch.tap()
        XCTAssertEqual(headers.count,3)
        second.press(forDuration: 1)
        tap("deleteSetFromMenu")
        tap("confirmDeleteSet")
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertEqual(headers.count,2)
        XCTAssertTrue(one.exists)
        captureEditorial("04 删除中间组后保留实绩", in: app)
    }

    @MainActor func testWorkoutSwipeDeletion() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiDisableCloudMigration", "-bojiDisableWorkoutActivity", "-bojiRestAlerts", "NO", "-bojiHealthKitEnabled", "NO", "-bojiResetSetReplyGuide"]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) { let button = app.buttons[id].firstMatch; reveal(button, in: app); XCTAssertTrue(button.waitForExistence(timeout: 6)); button.tap() }
        app.tabBars.buttons["训练"].tap(); app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        tap("addExercise"); tap("bodyPart_legs"); tap("exercise_leg-press")
        app.buttons["workoutOptions"].tap(); app.buttons["训练信息"].tap()
        replace(app.textFields["workoutTitle"], with: "剩余提案删除验收"); app.buttons["完成"].tap()
        tap("addExercise"); tap("bodyPart_core"); tap("exercise_plank")
        let headers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setHeader_'"))
        let first = headers.element(boundBy: 0); reveal(first, in: app); first.tap()
        openSetForEntry(1, in: app)
        tap("completeSet1")
        let skipGuide = app.buttons["skipSetReplyGuide"]
        XCTAssertTrue(skipGuide.waitForExistence(timeout: 7))
        captureEditorial("01 右滑引导", in: app)
        skipGuide.tap()
        XCTAssertTrue(skipGuide.waitForNonExistence(timeout: 2))
        tap("restSkip")
        let secondID = headers.element(boundBy: 1).identifier
        func menuTap(_ key: String) {
            let option = app.buttons[key].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5), key)
            XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 4))
            option.tap()
        }
        let second = app.buttons[secondID]; reveal(second, in: app); second.press(forDuration: 1); menuTap("deleteSetFromMenu")
        XCTAssertTrue(app.buttons["confirmDeleteSet"].firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["取消"].firstMatch.tap()
        XCTAssertEqual(headers.count, 6)
        reveal(second, in: app); second.press(forDuration: 1); menuTap("deleteSetFromMenu"); menuTap("confirmDeleteSet")
        XCTAssertEqual(headers.count, 5, "删除一组不能删除整个动作。")
        let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setOptions_'")).firstMatch
        reveal(options, in: app); options.tap()
        menuTap("deleteExercise")
        XCTAssertTrue(app.buttons["confirmDeleteExercise"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '其中 1 组已有记录'")).firstMatch.exists)
        app.buttons["confirmDeleteExercise"].firstMatch.tap()
        XCTAssertEqual(headers.count, 3)
        XCTAssertEqual(app.staticTexts.matching(identifier: "selectedExerciseName").count, 1)
        XCTAssertEqual(app.staticTexts["selectedExerciseName"].label, "平板支撑")
        reveal(headers.firstMatch, in: app); if headers.firstMatch.value as? String != "展开" { headers.firstMatch.tap() }
        openSetForEntry(1, in: app)
        XCTAssertTrue(app.textFields["时间"].waitForExistence(timeout: 4)); XCTAssertFalse(app.textFields["重量"].exists)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "Proposal 删除指定组和整个动作后保留计时动作"; image.lifetime = .keepAlways; add(image)
        app.buttons["saveWorkout"].tap()
    }

    @MainActor func testLiveCompletionFailureRecovery() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling", "-bojiFailNextLiveCompletion"]
        app.launch(); defer { app.terminate() }
        func tap(_ id: String) { let b = app.buttons[id].firstMatch; XCTAssertTrue(b.waitForExistence(timeout: 6)); reveal(b, in: app); b.tap() }
        func capture(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        app.tabBars.buttons["训练"].tap(); app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        tap("addExercise"); tap("bodyPart_legs"); tap("exercise_leg-press")
        app.buttons["workoutOptions"].tap(); app.buttons["训练信息"].tap()
        replace(app.textFields["workoutTitle"], with: "第二批失败重试验收")
        app.buttons["完成"].tap()
        tap("addExercise"); tap("bodyPart_core"); tap("exercise_plank")
        // Finish the first two sets in the editor; completing the third must switch exercises.
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setHeader_'" )).element(boundBy: 0)
        reveal(first, in: app); first.tap()
        openSetForEntry(1, in: app)
        tap("completeSet1"); allowNotificationsIfAsked()
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 5)); app.buttons["restChip"].tap()
        XCTAssertTrue(app.buttons["restPreset"].label.contains("2 分钟")); capture("Batch2 01 训练页默认两分钟")
        tap("restSkip"); openSetForEntry(2, in: app); tap("completeSet2")
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 5)); app.buttons["restChip"].tap(); tap("restSkip")
        XCUIDevice.shared.press(.home); try await Task.sleep(for: .seconds(2))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func island() { springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 26)).press(forDuration: 1.2) }
        island()
        let finish = springboard.buttons["完成第 3 组"]
        XCTAssertTrue(finish.waitForExistence(timeout: 8)); finish.tap()
        let retry = springboard.buttons["重试记录第 3 组"]
        XCTAssertTrue(retry.waitForExistence(timeout: 100), "保存失败后应保留同一组的重试入口。")
        capture("Batch2 02 本机保存失败后保留重试")
        retry.tap()
        try await Task.sleep(for: .seconds(2)); app.activate()
        // The previously failed request is retried once, with its original completion time.
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 100)); app.buttons["restChip"].tap()
        XCTAssertTrue(app.buttons["restPreset"].label.contains("3 分 30 秒"), "换动作休息应为 210 秒。")
        XCTAssertTrue(app.staticTexts["restKind"].label.contains("换动作休息"))
        capture("Batch2 03 重试成功并切换三分半休息")
    }

    @MainActor func testLiveActivityRestTimer() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling",
                               "-bojiRestSeconds", "180"]
        app.launch(); defer { app.terminate() }
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func remaining() -> Int { Int(app.staticTexts["restRemaining"].label.filter(\.isNumber)) ?? -1 }
        app.tabBars.buttons["训练"].tap()
        app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        reveal(app.buttons["addExercise"], in: app); app.buttons["addExercise"].tap()
        XCTAssertTrue(app.buttons["bodyPart_legs"].waitForExistence(timeout: 5)); app.buttons["bodyPart_legs"].tap()
        reveal(app.buttons["exercise_leg-press"], in: app); app.buttons["exercise_leg-press"].tap()
        openSetForEntry(1, in: app)
        reveal(app.buttons["次数Plus"].firstMatch, in: app); app.buttons["次数Plus"].firstMatch.tap()
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app); app.buttons["completeSet1"].firstMatch.tap()
        allowNotificationsIfAsked()
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 3)); app.buttons["restChip"].tap()
        XCTAssertTrue(app.staticTexts["restRemaining"].waitForExistence(timeout: 4))
        let initial = remaining()
        reveal(app.buttons["restSubtract30"], in: app); app.buttons["restSubtract30"].tap()
        XCTAssertLessThanOrEqual(remaining(), initial - 30)
        let reduced = remaining()
        app.buttons["restAdd30"].tap(); XCTAssertGreaterThanOrEqual(remaining(), reduced + 25)
        capture("Session 03 休息卡双向调整")
        let before = remaining(), readAt = Date()
        // 第一组完成后自动交给第二组，并沿用第一组的次数。
        XCTAssertTrue(app.buttons["quickEditSet2"].waitForExistence(timeout: 3), "完成后没有自动展开第二组。")
        XCTAssertTrue(app.staticTexts["沿用上一组"].exists)
        openSetForEntry(2, in: app)
        XCTAssertTrue(app.staticTexts["次数 · 沿用上一组"].exists)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func expandIsland(captureCompact: Bool = false) async throws {
            XCUIDevice.shared.press(.home)
            // SpringBoard can finish its Home animation before ActivityKit mounts the timer.
            let island = springboard.otherElements.matching(identifier: "regular.view").firstMatch
            if island.waitForExistence(timeout: 10) {
                try await Task.sleep(for: .milliseconds(450))
                if captureCompact { capture("灵动岛：休息倒计时（紧凑）") }
                island.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
            } else {
                if captureCompact { capture("灵动岛：等待系统显示") }
                springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 26)).press(forDuration: 1.2)
            }
        }
        try await expandIsland(captureCompact: true)
        let extend = springboard.buttons["+30 秒"]
        capture("灵动岛：长按后")
        XCTAssertTrue(extend.waitForExistence(timeout: 5)); capture("灵动岛：展开后的 +30 秒与跳过")
        extend.tap()
        try await Task.sleep(for: .seconds(2)); capture("灵动岛：+30 秒之后")
        app.activate()
        XCTAssertTrue(app.staticTexts["restRemaining"].waitForExistence(timeout: 4))
        // 没有加时的话，剩余时间应约为 before − 已过秒数；加时后应多出约 30 秒。
        func expected() -> Int { before + 30 - Int(Date().timeIntervalSince(readAt).rounded(.up)) - 3 }
        // Simulator App Intents may cold-launch their runner several seconds later.
        // Keep the same +30-second assertion; wait for actual dispatch instead of killing the app first.
        let deliveryDeadline = Date().addingTimeInterval(100)
        while remaining() < expected(), Date() < deliveryDeadline { try await Task.sleep(for: .milliseconds(500)) }
        XCTAssertGreaterThanOrEqual(remaining(), expected(), "灵动岛上的 +30 秒没有同步回训练页。")
        try await expandIsland()
        let subtract = springboard.buttons["−30 秒"]
        XCTAssertTrue(subtract.waitForExistence(timeout: 8)); capture("Session 04 灵动岛休息双向调整"); subtract.tap()
        try await Task.sleep(for: .seconds(2)); app.activate()
        let subtractDeadline = Date().addingTimeInterval(100)
        while remaining() > before - Int(Date().timeIntervalSince(readAt)) + 5, Date() < subtractDeadline { try await Task.sleep(for: .milliseconds(500)) }
        XCTAssertLessThanOrEqual(remaining(), before - Int(Date().timeIntervalSince(readAt)) + 5, "灵动岛上的 −30 秒没有同步回训练页。")
        reveal(app.buttons["restSkip"], in: app); app.buttons["restSkip"].tap()
        XCTAssertFalse(app.buttons["restChip"].waitForExistence(timeout: 2))
        // 不休息时，灵动岛展开后可以直接完成当前这一组，回到 App 能看到它已记录并开始休息。
        try await expandIsland()
        let complete = springboard.buttons["完成第 2 组"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5), "灵动岛没有显示完成这一组。"); capture("灵动岛：完成第 2 组")
        complete.tap(); try await Task.sleep(for: .seconds(1.5))
        app.activate()
        XCTAssertTrue(app.buttons["restChip"].waitForExistence(timeout: 100), "灵动岛完成一组后训练页没有开始休息。")
        let headers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setHeader_"))
        XCTAssertTrue(headers.element(boundBy: 1).staticTexts["已完成"].exists || app.staticTexts["activeTrainingSet"].label.contains("第 3 组"))
    }
    @MainActor func testSetEditAndReplacement() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch(); defer { app.terminate() }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        func active(_ number: Int) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "identifier == 'activeTrainingSet' AND label CONTAINS %@", "第 \(number) 组")).firstMatch
        }
        func complete(_ number: Int) {
            openSetForEntry(number, in: app)
            reveal(app.buttons["completeSet\(number)"].firstMatch, in: app); app.buttons["completeSet\(number)"].firstMatch.tap()
            if app.buttons["restSkip"].waitForExistence(timeout: 2) { allowNotificationsIfAsked(); reveal(app.buttons["restSkip"], in: app); app.buttons["restSkip"].tap() }
        }
        app.tabBars.buttons["训练"].tap()
        app.buttons["trainingOptions"].tap(); app.buttons["自由训练"].tap()
        reveal(app.buttons["addExercise"], in: app); app.buttons["addExercise"].tap()
        XCTAssertTrue(app.buttons["bodyPart_legs"].waitForExistence(timeout: 5)); app.buttons["bodyPart_legs"].tap()
        reveal(app.buttons["exercise_leg-press"], in: app); app.buttons["exercise_leg-press"].tap()
        // 计时由「开始训练」开始，与组数无关。
        let start = app.buttons["startPlannedWorkout"]; reveal(start, in: app); start.tap()
        XCTAssertTrue(app.staticTexts["workoutElapsed"].waitForExistence(timeout: 3)); XCTAssertTrue(app.buttons["finishWorkout"].exists)
        capture("开始训练后计时")
        openSetForEntry(1, in: app)
        reveal(app.buttons["次数Plus"].firstMatch, in: app); app.buttons["次数Plus"].firstMatch.tap()
        // 三组都做完后再加一组。
        complete(1); XCTAssertTrue(active(2).waitForExistence(timeout: 3))
        complete(2); XCTAssertTrue(active(3).waitForExistence(timeout: 3))
        complete(3)
        let headers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setHeader_"))
        let addSet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "addTrainingSet_")).firstMatch
        reveal(addSet, in: app); addSet.tap(); XCTAssertTrue(active(4).waitForExistence(timeout: 3))
        // 回头改第 3 组：只显示「确认修改」，确认后不重新计时，并回到新加的第 4 组。
        let third = headers.element(boundBy: 2); reveal(third, in: app); third.tap()
        XCTAssertTrue(active(3).waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["completeSet3"].exists)
        reveal(app.buttons["次数Plus"].firstMatch, in: app); app.buttons["次数Plus"].firstMatch.tap()
        XCTAssertTrue(app.buttons["confirmSetEdit3"].waitForExistence(timeout: 2)); XCTAssertFalse(app.buttons["completeSet3"].exists)
        capture("修改已完成的组：确认修改")
        reveal(app.buttons["confirmSetEdit3"], in: app); app.buttons["confirmSetEdit3"].tap()
        XCTAssertTrue(active(4).waitForExistence(timeout: 3), "改完上一组没有回到新加的第 4 组。")
        XCTAssertFalse(app.buttons["restChip"].exists, "确认修改不应开始休息计时。")
        // 换动作：看到正在换的动作与剩余组数，选中候选后先预览，再确认。
        let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "setOptions_")).firstMatch
        reveal(options, in: app); options.tap(); app.buttons["replaceExercise"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["replacementCurrent"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["confirmReplacement"].exists)
        capture("换动作：候选列表")
        let candidate = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier CONTAINS %@", "exercise_", "leg-press")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 3)); let chosen = candidate.label; candidate.tap()
        XCTAssertTrue(app.buttons["confirmReplacement"].waitForExistence(timeout: 3)); capture("换动作：选中并预览")
        app.buttons["confirmReplacement"].tap()
        let names = app.staticTexts.matching(identifier: "selectedExerciseName")
        XCTAssertTrue(names.element(boundBy: 1).waitForExistence(timeout: 5), "换动作后没有出现新动作。")
        XCTAssertTrue(chosen.contains(names.element(boundBy: 1).label), "换成的动作不是所选的：" + chosen)
        // 做完的组数不够也能结束：确认后离开训练页。
        let end = app.buttons["finishWorkout"]; XCTAssertTrue(end.isHittable)
        end.tap()
        XCTAssertTrue(app.buttons["confirmFinishWorkout"].firstMatch.waitForExistence(timeout: 4)); app.buttons["confirmFinishWorkout"].firstMatch.tap()
        dismissWorkoutSummary(in: app)
        XCTAssertFalse(app.staticTexts["workoutSummary"].waitForExistence(timeout: 3) && app.staticTexts["workoutSummary"].isHittable)
    }
    @MainActor func testAgentTab() async throws {
        struct Connection: Decodable {
            var baseURL: String, code: String, validationURL: String, triggerToken: String
            var followupID: String?, beforeAfter: Bool?
        }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableCloudMigration", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        XCTAssertEqual(app.tabBars.buttons.count, 4)
        app.tabBars.buttons["Personal Agent"].tap()
        XCTAssertTrue(app.navigationBars["Personal Agent"].waitForExistence(timeout: 5))
        let all = app.buttons["agentTab_feed"]
        XCTAssertTrue(all.waitForExistence(timeout: 15)); XCTAssertTrue(all.isSelected); all.tap()
        XCTAssertFalse(app.buttons["agentTab_ask"].exists)
        XCTAssertFalse(app.buttons["agentRoutineSetup"].exists)
        app.buttons["agentTab_reviews"].tap()
        let training = app.buttons["agentReviewRecord_agent-reviewed-workout"].firstMatch
        XCTAssertTrue(training.waitForExistence(timeout: 15), "只读训练评价应链接到真实完成的训练。")
        XCTAssertFalse(app.staticTexts["写好了一条本周复盘笔记。"].exists)
        capture("Agent V2 训练评价")
        if let id = config.followupID {
            let followup = app.buttons["agentFollowupDetails_" + id]
            XCTAssertTrue(followup.waitForExistence(timeout: 10))
            reveal(followup, in: app); followup.tap()
            XCTAssertTrue(app.navigationBars["补充说明"].waitForExistence(timeout: 8))
            let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
            XCTAssertTrue(field.exists); field.tap(); field.typeText("Grip tired in the final two sets.")
            let save = app.buttons["保存说明"]; XCTAssertTrue(save.isEnabled); save.tap()
            XCTAssertTrue(app.navigationBars["补充说明"].waitForNonExistence(timeout: 8))
            XCTAssertTrue(followup.waitForNonExistence(timeout: 10))
        }
        reveal(training, in: app); training.tap()
        XCTAssertTrue(app.staticTexts["workoutReviewTitle"].waitForExistence(timeout: 8))
        leaveWorkoutReview(in: app)
        app.buttons["agentTab_changes"].tap()
        XCTAssertFalse(training.exists)
        // 连接区列出外部 Agent；动态里有它登记的任务与写入的笔记。
        XCTAssertTrue(app.staticTexts["Claude 桌面"].firstMatch.waitForExistence(timeout: 15))
        let group = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentGroup_")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 15), "Agent 动态里没有外部任务。")
        XCTAssertTrue(app.staticTexts["写好了一条本周复盘笔记。"].exists)
        if config.beforeAfter == true {
            let diff = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "agentChange_", "第二版训练说明")).firstMatch
            XCTAssertTrue(diff.waitForExistence(timeout: 10))
            XCTAssertTrue(diff.label.contains("第一版训练说明"))
        }
        capture("Agent 01 资料更改与内联对比")
        let review = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentReview_")).firstMatch
        reveal(review, in: app); review.tap()
        XCTAssertTrue(app.navigationBars["更改详情"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["新增内容"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["agentGroupUndo"].exists)
        capture("Agent V2 完整更改对比")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let change = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentChange_")).firstMatch
        reveal(change, in: app); change.tap()
        XCTAssertTrue(app.navigationBars["修改审阅"].waitForExistence(timeout: 8)); XCTAssertTrue(app.staticTexts["Claude 桌面"].exists); capture("Agent 02 修改前后")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let undo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentUndo_")).firstMatch
        reveal(undo, in: app); undo.tap()
        XCTAssertTrue(app.buttons["撤销全部修改"].firstMatch.waitForExistence(timeout: 3)); app.buttons["撤销全部修改"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已全部撤销"].waitForExistence(timeout: 10), "按任务撤销后没有显示已撤销。")
        capture("Agent 03 按任务撤销")
        // 推送：添加常驻 Agent 的 webhook，列表显示名称与地址；再从菜单删除。
        app.buttons["agentTab_connect"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["agentConnections"].waitForExistence(timeout: 5))
        // 邀请 Agent：3 步视觉向导（选品牌 → 选资料磁贴与读写权限 → 复制毛毡邀请卡）→ 手机弹出确认 → 允许后列表出现，详情有访问记录，可撤销。
        let createInvite = app.buttons["agentInviteCreate"]; XCTAssertTrue(createInvite.waitForExistence(timeout: 8)); reveal(createInvite, in: app); capture("Agent 04 连接页"); createInvite.tap()
        XCTAssertTrue(app.navigationBars["邀请 Agent"].waitForExistence(timeout: 5))
        let nextStep = app.buttons["agentInviteNext"]
        XCTAssertTrue(nextStep.waitForExistence(timeout: 5))
        XCTAssertFalse(nextStep.isEnabled)
        app.buttons["dots"].tap(); XCTAssertTrue(nextStep.isEnabled)
        capture("Agent 05a 选择助手品牌")
        nextStep.tap()
        let generate = app.buttons["agentLinkGenerate"]
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["agentLinkWrite"].value as? String, "0")
        let bodyKind = app.buttons["agentKind_body"]; reveal(bodyKind, in: app); XCTAssertEqual(bodyKind.value as? String, "1")
        bodyKind.tap(); XCTAssertEqual(bodyKind.value as? String, "0")
        capture("Agent 05b 邀请 Agent 权限磁贴"); generate.tap()
        let copy = app.buttons["agentInviteCopy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 8), "生成后应提供复制邀请。")
        copy.tap()
        XCTAssertTrue(app.buttons["agentInviteCopy"].label.contains("已复制"))
        capture("Agent 06 邀请已生成")
        app.buttons["agentLinkDone"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentInviteRow_")).firstMatch.waitForExistence(timeout: 8))
        // The fixture claims the exact invitation returned by the service, without exposing it again in the UI.
        var claim = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL)))
        claim.setValue(config.triggerToken, forHTTPHeaderField: "x-validation-token")
        let (claimData, claimResponse) = try await URLSession.shared.data(for: claim)
        XCTAssertEqual((claimResponse as? HTTPURLResponse)?.statusCode, 200, String(decoding: claimData, as: UTF8.self))
        let claimed = try XCTUnwrap(JSONSerialization.jsonObject(with: claimData) as? [String: String])
        let inviteURL = try XCTUnwrap(claimed["url"])
        XCTAssertTrue(inviteURL.hasPrefix("https://boji-validation.invalid/boji/i/") && inviteURL.hasSuffix("/mcp"))
        XCTAssertEqual(claimed["code"]?.count, 2)
        let email = app.staticTexts["agentApprovalEmail"]
        XCTAssertTrue(email.waitForExistence(timeout: 30), "手机没有弹出连接确认。")
        XCTAssertEqual(email.label, "agent-inbox@example.test")
        XCTAssertFalse(app.staticTexts["agentApprovalCode"].exists)
        XCTAssertTrue(app.staticTexts["连接来源：https://chatgpt.com"].exists)
        XCTAssertTrue(app.staticTexts["客户端名称：ChatGPT"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "训练、饮食、计划与笔记、目标与偏好")).firstMatch.exists)
        capture("Agent 07 手机确认账户、来源与授权范围"); app.buttons["agentApprovalAllow"].tap()
        XCTAssertTrue(email.waitForNonExistence(timeout: 8))
        let connectionRow = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentConnectionRow_")).firstMatch
        XCTAssertTrue(connectionRow.waitForExistence(timeout: 10), "允许后列表里没有这个 Agent。")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "只读 · 训练、饮食、计划与笔记、目标与偏好 · 还没用过")).firstMatch.exists)
        capture("Agent 08 已接入")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let avatarStack = app.buttons["agentAvatarStack"]
        XCTAssertTrue(avatarStack.waitForExistence(timeout: 15))
        avatarStack.tap()
        let avatar = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentAvatar_")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(avatar.frame.height, 44)
        capture("I1 多助手头像栈展开")
        app.buttons["agentAvatarCollapse"].tap()
        XCTAssertTrue(avatarStack.waitForExistence(timeout: 5))
        avatarStack.tap()
        avatar.tap()
        XCTAssertTrue(app.navigationBars["Agent 详情"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["agentOverviewOpen"].tap()
        XCTAssertTrue(app.navigationBars["Agent 总览"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["agentTab_connect"].tap()
        XCTAssertTrue(connectionRow.waitForExistence(timeout: 8))
        connectionRow.tap()
        XCTAssertTrue(app.navigationBars["Agent 连接"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["这 7 天它还没调用过波吉。"].waitForExistence(timeout: 5))
        let revoke = app.buttons["agentLinkRevoke"]; reveal(revoke, in: app); revoke.tap()
        XCTAssertTrue(app.buttons["agentRemovalConfirm"].waitForExistence(timeout: 5)); app.buttons["agentRemovalConfirm"].tap()
        XCTAssertTrue(app.navigationBars["管理"].waitForExistence(timeout: 8))
        XCTAssertTrue(connectionRow.waitForNonExistence(timeout: 8), "撤销后 Agent 仍在列表里。")
        XCTAssertFalse(app.buttons["agentLinkCreate"].exists)
        let routine = app.buttons["agentRoutineSetup"]; reveal(routine, in: app); routine.tap()
        XCTAssertTrue(app.textFields["pushURL"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["pushName"].value as? String, "Grok Bot")
        XCTAssertTrue(app.textFields["pushSecret"].exists)
        let followupSwitch = app.switches["pushKind_followup"]
        reveal(followupSwitch, in: app); XCTAssertEqual(followupSwitch.value as? String, "1")
        XCTAssertFalse(app.buttons["pushSave"].isEnabled)
        capture("Agent V2 管理页自动简报设置")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let addPush = app.buttons["agentPushAdd"]; reveal(addPush, in: app); addPush.tap()
        XCTAssertTrue(app.navigationBars["添加推送"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pushSave"].isEnabled)
        app.textFields["pushName"].tap(); app.textFields["pushName"].typeText("Grok Bot")
        app.textFields["pushURL"].tap(); app.textFields["pushURL"].typeText("https://boji-validation.invalid/hook")
        app.textFields["pushSecret"].tap(); app.textFields["pushSecret"].typeText("validation-key")
        app.buttons["pushSave"].tap()
        let pushRow = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "agentPushRow_")).firstMatch
        XCTAssertTrue(pushRow.waitForExistence(timeout: 8), "添加后没有出现推送地址。")
        XCTAssertTrue(app.staticTexts["Grok Bot"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "boji-validation.invalid")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["还没有推送过"].exists)
        reveal(pushRow, in: app); capture("Agent 10 推送地址")
        pushRow.tap()
        XCTAssertTrue(app.staticTexts["https://boji-validation.invalid/hook"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["已设置，不再显示"].exists)
        capture("Agent 11 推送详情")
        let deletePush = app.buttons["agentPushDelete"]; reveal(deletePush, in: app); deletePush.tap()
        XCTAssertTrue(app.buttons["agentRemovalConfirm"].waitForExistence(timeout: 5)); app.buttons["agentRemovalConfirm"].tap()
        XCTAssertTrue(app.navigationBars["管理"].waitForExistence(timeout: 8))
        XCTAssertTrue(pushRow.waitForNonExistence(timeout: 8), "删除后推送地址仍在。")
        let rules = app.descendants(matching: .any)["agentRules"]; reveal(rules, in: app)
        XCTAssertTrue(rules.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let toggle = app.switches["agentWriteToggle"]; reveal(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "1"); toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "已暂停")).firstMatch.waitForExistence(timeout: 8))
        capture("Agent 12 暂停写入")
        // 记录已并入「我的」。
        openRecords(app, "笔记"); capture("Agent 13 我的页里的记录")
    }
    /// 动作历史与纪录（合成 fixture，口径见 shared/fixtures/analytics-cases.json），以及 Agent 栏「在我的 Agent 里问」。
    /// 计划页直接换动作：右滑或「更换」在计划页打开换动作，不先进入训练页；确认后进入训练并定位到新动作。
    @MainActor func testPlanSwipeReplacement() async throws {
        struct Connection: Decodable { var baseURL: String, code: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        XCTAssertTrue(app.tabBars.buttons["训练"].waitForExistence(timeout: 20)); app.tabBars.buttons["训练"].tap()
        let card = app.buttons["openPlanExercise1"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "计划第一个动作没有出现。")
        XCTAssertTrue(app.descendants(matching: .any)["swipeReplaceHint"].exists, "第一次应提示右滑更换。")
        capture("Swap 01 计划页与右滑提示")
        card.swipeRight()
        XCTAssertTrue(app.descendants(matching: .any)["replacementCurrent"].waitForExistence(timeout: 6), "右滑应直接打开换动作。")
        XCTAssertFalse(app.buttons["completeSet1"].exists, "换动作前不应先进入训练页。")
        XCTAssertFalse(app.descendants(matching: .any)["replacementReason_器械被占"].exists, "换动作不再询问原因。")
        XCTAssertTrue(app.textFields["replacementSearch"].exists)
        XCTAssertTrue(app.buttons["replacementPart_recommended"].exists && app.buttons["replacementPart_legs"].exists)
        // 推荐里第一位应是与腿举同一动作模式的动作（同肌群）。
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exercise_'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5)); XCTAssertTrue(first.label.contains("同肌群"), "推荐第一位应标「同肌群」：" + first.label)
        capture("Swap 02 换动作：搜索与部位")
        app.buttons["replacementPart_back"].tap()
        let back = app.buttons["exercise_lat-pulldown"]
        XCTAssertFalse(back.exists, "计划里已有的动作不应出现在候选中。")
        app.buttons["replacementPart_recommended"].tap()
        let chosenName = first.label.components(separatedBy: ",").first ?? ""
        first.tap()
        XCTAssertTrue(app.buttons["confirmReplacement"].waitForExistence(timeout: 4)); capture("Swap 03 选中并预览")
        app.buttons["confirmReplacement"].tap()
        let active = app.staticTexts["activeTrainingSet"]
        XCTAssertTrue(active.waitForExistence(timeout: 10), "确认后应进入训练页。")
        XCTAssertFalse(active.label.contains("腿举"), "当前组应是换上的动作：" + active.label + " / " + chosenName)
        capture("Swap 04 进入训练并定位到新动作")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["swipeReplaceHint"].exists, "用过一次后不再提示。")
    }

    /// F-4 体重：服务端预置三种来源的合成体重（scripts/validate-body-ui.ts），手机显示趋势、手动记录并同步。
    @MainActor func testBodyWeight() async throws {
        struct Connection: Decodable { var baseURL: String, code: String, validationURL: String, triggerToken: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func waitLabel(_ target: XCUIElement, contains text: String) -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: target)], timeout: 20) == .completed
        }

        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        let latest = element("bodyLatest")
        XCTAssertTrue(waitLabel(latest, contains: "最新体重 70.4 公斤"), "最新一次应来自 Apple 健康来源的 70.4：" + latest.label)
        XCTAssertTrue(latest.label.contains("30 天变化 -1.2 公斤"), latest.label)
        capture("Body 01 体重卡")

        latest.tap()
        XCTAssertTrue(app.navigationBars["体重记录"].waitForExistence(timeout: 8))
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'bodyRow_'")).allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTAssertTrue(rows.contains("Apple 健康") && rows.contains("Agent 写入") && rows.contains("手动记录") && rows.contains("体脂 18.5%"), rows)
        capture("Body 02 全部体重记录与来源")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let addButton = app.buttons["bodyAdd"]; XCTAssertTrue(addButton.waitForExistence(timeout: 8)); addButton.tap()
        let weight = app.textFields["体重"]; XCTAssertTrue(weight.waitForExistence(timeout: 8)); weight.tap(); weight.typeText("69.8")
        capture("Body 03 手动记录"); app.buttons["bodySave"].tap()
        XCTAssertTrue(waitLabel(element("bodyLatest"), contains: "最新体重 69.8 公斤"), element("bodyLatest").label)

        var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL + "/verify")))
        request.httpMethod = "POST"; request.setValue(config.triggerToken, forHTTPHeaderField: "X-Validation-Token")
        let (body, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, String(data: body, encoding: .utf8) ?? "")
        capture("Body 04 手动体重已同步")
    }

    /// F-5 托管首次引导 + F-3 营养目标。服务端为隔离的托管 hub（scripts/validate-hosted-ui.ts）。
    /// 模拟器没有摄像头：用同一解析器与确认页的 -bojiInvitationURL 代替扫描结果。
    @MainActor func testHostedOnboardingAndNutritionTargets() async throws {
        struct Connection: Decodable { var invitationURL: String, validationURL: String, triggerToken: String, accountLabel: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        let base = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func trigger(_ mode: String) async throws {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.validationURL + "/" + mode)))
            request.httpMethod = "POST"; request.setValue(config.triggerToken, forHTTPHeaderField: "X-Validation-Token")
            let (body, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, String(data: body, encoding: .utf8) ?? "")
        }
        func waitLabel(_ target: XCUIElement, contains text: String, timeout: TimeInterval = 20) -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: target)], timeout: timeout) == .completed
        }

        // 未连接：「我的」顶部出现连接提示，打开后可选择托管或自己的 Mac。
        app.launchArguments = base; app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(element("connectPrompt").waitForExistence(timeout: 8), "未连接时「我的」应提示连接。")
        app.buttons["connectPromptOpen"].tap()
        XCTAssertTrue(element("connectHosted").waitForExistence(timeout: 8)); XCTAssertTrue(element("connectMac").exists)
        XCTAssertTrue(app.buttons["connectHostedScan"].exists); XCTAssertTrue(app.buttons["connectMacManual"].exists)
        capture("Hosted 01 选择连接方式")

        // 扫描结果：托管邀请（配对码带账号前缀）进入原确认页。
        app.terminate(); app.launchArguments = base + ["-bojiInvitationURL", config.invitationURL]; app.launch()
        XCTAssertTrue(app.staticTexts["invitationServiceName"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["invitationServiceName"].label, "波吉托管 · " + config.accountLabel)
        capture("Hosted 02 托管邀请确认"); app.buttons["confirmInvitation"].tap()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        XCTAssertFalse(element("connectPrompt").waitForExistence(timeout: 3), "连接后不再提示。")

        // 波吉账号：显示邀请名称，可在 App 内生成 Agent 连接码。
        let settings = app.buttons["settings"]; reveal(settings, in: app); settings.tap()
        let account = app.buttons["openAccount"]; reveal(account, in: app); account.tap()
        XCTAssertTrue(waitLabel(element("accountLabel"), contains: config.accountLabel), "波吉账号页应显示邀请名称。")
        let issue = app.buttons["agentCodeIssue"]; reveal(issue, in: app); issue.tap()
        XCTAssertTrue(app.staticTexts["agentCodeValue"].waitForExistence(timeout: 15), "应生成一次性 Agent 连接码。")
        capture("Hosted 03 托管账号与 Agent 连接码")
        try await trigger("agent-code")

        // 饮食：Agent 建议的目标（合成）显示达成情况与依据。
        app.tabBars.buttons["饮食"].tap()
        let calories = element("dailyCaloriesTarget")
        XCTAssertTrue(waitLabel(calories, contains: "热量目标 2,000"), "热量应显示目标：" + calories.label)
        XCTAssertTrue(calories.label.contains("还差 1,100 kcal"), calories.label)
        let protein = element("dailyNutrient_蛋白质")
        XCTAssertTrue(protein.label.contains("60 克") && protein.label.contains("目标 120 克") && protein.label.contains("还差 60 g"), protein.label)
        XCTAssertTrue(element("dailyNutrient_碳水").label.contains("目标未设置"), "未设置的项不计算。")
        capture("Hosted 04 饮食按目标显示达成")

        // 改蛋白质目标：依据随数值改动清除，热量目标保留。
        let edit = app.buttons["editNutritionTargets"]; reveal(edit, in: app); edit.tap()
        XCTAssertTrue(app.staticTexts["nutritionTargetBasis"].waitForExistence(timeout: 8))
        let field = app.textFields["每日蛋白质"]; reveal(field, in: app)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "150")
        XCTAssertFalse(app.staticTexts["nutritionTargetBasis"].exists, "改动数值后不再显示原依据。")
        capture("Hosted 05 修改目标"); app.buttons["saveProfile"].tap()
        XCTAssertTrue(waitLabel(element("dailyNutrient_蛋白质"), contains: "目标 150 克"))
        try await trigger("targets")
        capture("Hosted 06 新目标已同步")

        // 断开：同步后回到未连接，本机副本清空，「我的」重新提示连接。
        app.tabBars.buttons["我的"].tap()
        // 「我的」这一栏还停在之前进入的「波吉账号」页：退回设置页。
        let disconnect = app.buttons["disconnectService"]
        for _ in 0..<3 where !disconnect.waitForExistence(timeout: 2) {
            if app.buttons["settings"].exists { reveal(app.buttons["settings"], in: app); app.buttons["settings"].tap() }
            else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        }
        reveal(disconnect, in: app); disconnect.tap()
        XCTAssertTrue(app.buttons["同步后断开"].firstMatch.waitForExistence(timeout: 5)); app.buttons["同步后断开"].firstMatch.tap()
        XCTAssertTrue(app.buttons["openConnectOnboarding"].waitForExistence(timeout: 20), "断开后设置里应显示连接入口。")
        XCTAssertFalse(app.staticTexts["pairingStatus"].exists)
        capture("Hosted 07 断开后的设置")
        app.buttons["openConnectOnboarding"].tap()
        XCTAssertTrue(element("connectHosted").waitForExistence(timeout: 8)); XCTAssertTrue(element("connectMac").exists)
        XCTAssertTrue(app.buttons["connectMacScan"].exists); XCTAssertTrue(app.buttons["connectMacManual"].exists)
        capture("Hosted 08 精简后的连接方式")
        app.buttons["connectMacManual"].tap()
        XCTAssertTrue(app.textFields["serviceURL"].waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["pairService"].exists)
        capture("Hosted 09 手动配对")
        app.terminate(); app.launchArguments = base; app.launch()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(element("connectPrompt").waitForExistence(timeout: 8), "断开后「我的」应重新提示连接。")
        app.tabBars.buttons["饮食"].tap()
        XCTAssertTrue(app.staticTexts["目标未设置，暂不计算达成率。"].waitForExistence(timeout: 8), "断开后本机副本应清空，营养目标不再显示。")
        XCTAssertFalse(element("dailyCaloriesTarget").exists)
        capture("Hosted 10 断开后重新启动")
    }

    @MainActor func testExerciseHistoryAndAgentAsk() async throws {
        struct Connection: Decodable { var baseURL: String, code: String }
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch(); defer { app.terminate() }
        func capture(_ name: String) { let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image) }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

        // 「我的」：近 12 周训练量 → 动作纪录。
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 20)); app.tabBars.buttons["我的"].tap()
        let open = app.buttons["openPersonalRecords"]
        reveal(open, in: app)
        XCTAssertTrue(element("weeklyVolumeCard").exists); capture("History 01 近 12 周训练量")
        open.tap()
        let bench = app.buttons["personalRecord_barbell-bench-press"]
        XCTAssertTrue(bench.waitForExistence(timeout: 20), "动作纪录里没有杠铃卧推。")
        XCTAssertTrue(app.buttons["personalRecord_leg-press"].exists)
        XCTAssertFalse(app.buttons["personalRecord_pull-up"].exists, "没有重量的自重动作不列入纪录。")
        capture("History 02 动作纪录")

        // 卧推：上一周 70 × 3 是最大重量与最佳估算 1RM（77）；归档训练里的 100 kg 不计入。
        bench.tap()
        XCTAssertTrue(app.staticTexts["exerciseHistoryTitle"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["exerciseHistoryTitle"].label, "杠铃卧推")
        let cards = element("exerciseRecordCards")
        XCTAssertTrue(cards.waitForExistence(timeout: 5))
        let labels = cards.descendants(matching: .any).allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTAssertTrue(labels.contains("估算 1RM") && labels.contains("77"), "估算 1RM 纪录应为 77：" + labels)
        XCTAssertTrue(labels.contains("最大重量") && labels.contains("70"), "最大重量应为 70：" + labels)
        XCTAssertFalse(labels.contains("100"), "归档训练不应计入纪录：" + labels)
        XCTAssertTrue(app.buttons["exerciseSession_w-push-1013"].exists, "上一周的卧推训练应出现在历史里。")
        XCTAssertFalse(app.buttons["exerciseSession_w-archived"].exists)
        capture("History 03 卧推历史与纪录")
        let session = app.buttons["exerciseSession_w-push-1013"]; reveal(session, in: app); session.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5)); capture("History 04 打开那次训练")
        // 训练页是健身房模式，隐藏底栏；返回历史页后底栏恢复。
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.buttons["Personal Agent"].waitForExistence(timeout: 8), "返回动作历史后底栏应恢复。")

        // Agent 栏：提示复制后打开外部 Agent（模拟器里由 Safari 打开网页版）。
        app.tabBars.buttons["Personal Agent"].tap()
        XCTAssertTrue(app.buttons["agentTab_connect"].waitForExistence(timeout: 10)); app.buttons["agentTab_connect"].tap()
        let ask = app.buttons["agentOpen_muse"]
        reveal(ask, in: app)
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["agentOpen_chatgpt"].exists)
        XCTAssertFalse(app.buttons["agentAsk_lastWorkout"].exists)
        capture("History 05 打开外部 Agent")
        ask.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "点按后应打开外部 Agent 网页。")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "History 06 外部 Agent 已打开"; shot.lifetime = .keepAlways; add(shot)
        safari.terminate(); app.activate()
    }
    func testTrainingExperienceAccessibility() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiDisableSyncPolling"]
        app.launch(); app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["openProgramLibrary"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].firstMatch.exists)
        let overview = XCTAttachment(screenshot: app.screenshot()); overview.name = "较大文字与减少动态效果：首页"; overview.lifetime = .keepAlways; add(overview)
        reveal(app.buttons["playPlanExercise1"], in: app); app.buttons["playPlanExercise1"].tap()
        let poses = app.segmentedControls["exercisePoseSelector"]
        reveal(poses, in: app)
        XCTAssertFalse(app.buttons["toggleExerciseDemo"].exists)
        poses.buttons["结束姿势"].tap()
        let staticDemo = app.descendants(matching: .any).matching(identifier: "exerciseDemo_dumbbell-bench-press").firstMatch
        XCTAssertEqual(staticDemo.value as? String, "姿势 2")
        poses.buttons["起始姿势"].tap(); XCTAssertEqual(staticDemo.value as? String, "姿势 1")
        let demo = XCTAttachment(screenshot: app.screenshot()); demo.name = "较大文字与减少动态效果：静态姿势"; demo.lifetime = .keepAlways; add(demo)
        app.terminate()
    }
    override func setUpWithError() throws {
        continueAfterFailure = false
        // 第一次组间休息会询问通知权限（休息结束提醒）。
        addUIInterruptionMonitor(withDescription: "通知权限") { alert in
            for label in ["允许", "Allow"] where alert.buttons[label].exists { alert.buttons[label].tap(); return true }
            return false
        }
    }
    /// 系统通知权限弹窗在 SpringBoard 里；出现就允许，没有就跳过。
    func allowNotificationsIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "Allow"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.5) { button.tap(); return }
        }
    }
    func testPhoneTrainingPlanReadOnly() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.buttons["featuredTrainingPlan"].waitForExistence(timeout: 15))
        let overview = XCTAttachment(screenshot: app.screenshot()); overview.name = "真机：训练计划首页"; overview.lifetime = .keepAlways; add(overview)
        app.buttons["featuredTrainingPlan"].tap()
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["pageTitle"].exists)
        reveal(app.staticTexts["planExerciseTarget1"], in: app)
        XCTAssertTrue(app.staticTexts["planExerciseName1"].exists)
        XCTAssertTrue(app.buttons["workoutFromPlan"].isHittable)
        let exercises = XCTAttachment(screenshot: app.screenshot()); exercises.name = "真机：动作清单与开始训练入口"; exercises.lifetime = .keepAlways; add(exercises)
        // Read-only UI navigation: no plan edits, starts, set completions, or Agent calls.
        app.terminate()
    }
    func testTrainingPlanLargeText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        try XCTSkipIf(!app.buttons["selectPlan_plan-ui-push"].waitForExistence(timeout: 5), "先运行隔离的计划界面联调准备本地资料。")
        app.buttons["selectPlan_plan-ui-push"].tap()
        let dashboard = XCTAttachment(screenshot: app.screenshot()); dashboard.name = "较大文字：训练首页"; dashboard.lifetime = .keepAlways; add(dashboard)
        app.buttons["featuredTrainingPlan"].tap()
        reveal(app.staticTexts["planExerciseTarget1"], in: app)
        XCTAssertEqual(app.staticTexts["planExerciseTarget1"].label, "8–12")
        XCTAssertTrue(app.buttons["workoutFromPlan"].isHittable)
        let targets = XCTAttachment(screenshot: app.screenshot()); targets.name = "较大文字：动作卡与固定训练入口"; targets.lifetime = .keepAlways; add(targets)
        app.terminate()
    }
    @MainActor func testTrainingPlanPresentation() async throws {
        try XCTSkipIf(true, "历史 Agent 界面已移除；当前简化流程使用 testSimpleTrainingFlow 验证。")
        struct Connection: Decodable { var baseURL: String, code: String, triggerToken: String, planUITitle: String, firstExercise: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: url))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func snapshot() async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.baseURL + "/validation/plan-snapshot")))
            request.setValue("Bearer " + config.triggerToken, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.staticTexts[config.planUITitle].firstMatch.waitForExistence(timeout: 20))
        capture("01 训练首页：切换推拉腿计划")
        app.buttons["featuredTrainingPlan"].tap()
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["pageTitle"].exists, "训练计划仍在使用通用文字编辑表单。")
        XCTAssertFalse(app.otherElements["trainingPlanWeekdays"].exists, "循环计划被误画为固定星期。")
        XCTAssertTrue(app.staticTexts["安排"].firstMatch.exists)
        capture("02 计划详情：循环安排与恢复提醒")
        reveal(app.staticTexts["planExerciseTarget1"], in: app)
        XCTAssertEqual(app.staticTexts["planExerciseName1"].label, config.firstExercise)
        XCTAssertEqual(app.staticTexts["planExerciseTarget1"].label, "8–12")
        XCTAssertEqual(app.staticTexts["planExerciseWeight1"].label, "未填")
        capture("03 动作卡：顺序、器械和次数范围")
        app.buttons["planExerciseTip1"].tap()
        XCTAssertTrue(app.buttons["workoutFromPlan"].isHittable, "开始训练入口没有固定在屏幕底部。")
        app.buttons["workoutFromPlan"].tap()
        XCTAssertTrue(app.textFields["workoutTitle"].waitForExistence(timeout: 8))
        app.buttons["saveWorkout"].tap()
        XCTAssertTrue(app.buttons["workoutFromPlan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["workoutFromPlan"].label.contains("继续这次训练"))
        app.buttons["workoutFromPlan"].tap()
        XCTAssertTrue(app.textFields["workoutTitle"].waitForExistence(timeout: 8))
        app.buttons["saveWorkout"].tap()
        var saved: [String: Any] = [:]
        for _ in 0..<40 {
            saved = try await snapshot()
            if saved["workoutCount"] as? Int == 1 { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(saved["workoutCount"] as? Int, 1, "再次进入计划重复生成训练。")
        XCTAssertEqual(saved["unknownActualsPreserved"] as? Bool, true)
        app.buttons["trainingPlanOptions"].tap()
        app.buttons["编辑计划"].tap()
        XCTAssertTrue(app.textFields["pageTitle"].waitForExistence(timeout: 5))
        let titleField = app.textFields["pageTitle"]
        titleField.tap()
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        titleField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: config.planUITitle.count))
        titleField.typeText(config.planUITitle + " · 已编辑")
        app.buttons["savePage"].tap()
        XCTAssertTrue(app.staticTexts["trainingPlanTitle"].waitForExistence(timeout: 5))
        guard app.staticTexts["trainingPlanTitle"].label == config.planUITitle + " · 已编辑" else {
            XCTFail("编辑后的计划标题不正确：" + app.staticTexts["trainingPlanTitle"].label); return
        }
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.staticTexts[config.planUITitle + " · 已编辑"].firstMatch.waitForExistence(timeout: 10))
        let legs = app.buttons["selectPlan_plan-ui-legs"]
        if !legs.isHittable { app.scrollViews.containing(.button, identifier: "selectPlan_plan-ui-legs").firstMatch.swipeLeft() }
        legs.tap()
        app.buttons["featuredTrainingPlan"].tap()
        reveal(app.staticTexts["planExerciseTarget6"], in: app)
        XCTAssertEqual(app.staticTexts["planExerciseTarget6"].label, "30–45")
        XCTAssertTrue(app.staticTexts["秒 / 组"].exists, "按秒训练的动作被显示为次数。")
        capture("04 平板支撑：保留按秒计时的目标")
        app.tabBars.buttons["工作区"].tap()
        reveal(app.staticTexts["每周三天 · 界面验证"].firstMatch, in: app)
        app.staticTexts["每周三天 · 界面验证"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["每周安排"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["trainingPlanWeekdays"].exists)
        capture("05 固定星期计划：真实训练日")
        app.buttons["workoutFromPlan"].tap()
        XCTAssertTrue(app.textFields["workoutTitle"].waitForExistence(timeout: 8))
        openSetForEntry(1, in: app)
        reveal(app.textFields["时间"].firstMatch, in: app)
        XCTAssertEqual(app.textFields["时间"].firstMatch.value as? String, "40")
        XCTAssertTrue(app.staticTexts["秒"].exists)
        capture("06 训练记录：平板支撑按秒预填")
        app.buttons["saveWorkout"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        reveal(app.staticTexts["待准备动作 · 界面验证"].firstMatch, in: app)
        app.staticTexts["待准备动作 · 界面验证"].firstMatch.tap()
        XCTAssertTrue(app.buttons["workoutFromPlan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["workoutFromPlan"].label.contains("让 Agent 准备动作"))
        app.buttons["workoutFromPlan"].tap()
        reveal(app.staticTexts["modelSuggestion"], in: app)
        XCTAssertTrue(app.staticTexts["modelSuggestion"].label.contains("5.6 Terra"))
        app.buttons["取消"].tap()
        saved = try await snapshot()
        XCTAssertEqual(saved["workoutCount"] as? Int, 2)
        XCTAssertEqual(saved["planTextAndTargetsPreserved"] as? Bool, true)
        app.terminate()
    }
    @MainActor func testExternalAgentPush() async throws {
        try XCTSkipIf(true, "历史 Agent 界面已移除；当前简化流程使用 testSimpleTrainingFlow 验证。")
        struct Connection: Decodable { var baseURL: String, code: String, triggerToken: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))
        let config = try JSONDecoder().decode(Connection.self, from: Data(contentsOf: url))
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code, "-bojiDisableSyncPolling"]
        app.launch()
        app.tabBars.buttons["工作区"].tap()
        XCTAssertTrue(app.staticTexts["外部同步测试页"].firstMatch.waitForExistence(timeout: 15))
        func fixture(_ path: String, method: String = "GET") async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: config.baseURL + path)))
            request.httpMethod = method
            request.setValue("Bearer " + config.triggerToken, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        var streamActive = false
        for _ in 0..<30 {
            streamActive = try await fixture("/validation/ready")["streamActive"] as? Bool == true
            if streamActive { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertTrue(streamActive, "App 没有连接实时更新流。")
        _ = try await fixture("/validation/push", method: "POST")
        let started = Date()
        XCTAssertTrue(app.staticTexts["外部同步已完成"].firstMatch.waitForExistence(timeout: 5), "关闭轮询时，外部修改未通过实时更新进入 App。")
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        app.buttons["Agent 任务"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Codex · 外部任务"].firstMatch.waitForExistence(timeout: 5))
        app.buttons.containing(.staticText, identifier: "外部接口测试：更新页面并交回结果").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["agentResult"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["agentResult"].firstMatch.label, "外部修改与结果已交回波吉。")
        XCTAssertEqual(app.staticTexts["taskModel"].label, "Codex · 外部任务")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "关闭轮询后，外部修改与任务结果实时进入波吉"
        image.lifetime = .keepAlways
        add(image)
        app.terminate()
    }
    func testOfflineRecordsSurviveRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        app.buttons["newWorkout"].tap()
        replace(app.textFields["workoutTitle"], with: "界面测试训练")
        app.buttons["完成输入"].tap()
        XCTAssertFalse(app.datePickers["workoutDatePicker"].exists)
        app.buttons["adjustWorkoutTime"].tap()
        XCTAssertTrue(app.datePickers["workoutDatePicker"].exists)
        app.buttons["adjustWorkoutTime"].tap()
        reveal(app.buttons["addExercise"], in: app)
        app.buttons["addExercise"].tap()
        XCTAssertTrue(app.buttons["bodyPart_legs"].waitForExistence(timeout: 5))
        let bodyImage = XCTAttachment(screenshot: app.screenshot()); bodyImage.name = "身体部位选动作"; bodyImage.lifetime = .keepAlways; add(bodyImage)
        app.buttons["bodyMap_chest"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)).tap()
        XCTAssertTrue(app.buttons["exercise_machine-chest-press"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["bodyPart_legs"].tap()
        reveal(app.buttons["exercise_leg-press"], in: app)
        app.buttons["exercise_leg-press"].tap()
        XCTAssertTrue(app.staticTexts["腿举机"].firstMatch.waitForExistence(timeout: 5))
        openSetForEntry(1, in: app)
        replace(app.textFields["重量"].firstMatch, with: "40")
        replace(app.textFields["次数"].firstMatch, with: "8")
        app.buttons["完成输入"].tap()
        chooseExertion(8, in: app)
        app.buttons["addSetNotes1"].firstMatch.tap()
        replace(app.textFields["setNotes1"].firstMatch, with: "大腿前侧发力，最后两次吃力")
        app.buttons["完成输入"].tap()
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app)
        app.buttons["completeSet1"].firstMatch.tap()
        let trainingImage = XCTAttachment(screenshot: app.screenshot()); trainingImage.name = "逐组记录与力竭指数"; trainingImage.lifetime = .keepAlways; add(trainingImage)
        app.buttons["saveWorkout"].tap()
        XCTAssertTrue(app.staticTexts["界面测试训练"].waitForExistence(timeout: 5))
        app.tabBars.buttons["饮食"].tap()
        app.buttons["newMeal"].tap()
        replace(app.textFields["mealTitle"], with: "界面测试备选餐")
        replace(app.textFields["foodName"].firstMatch, with: "测试米饭")
        replace(app.textFields["foodQuantity"].firstMatch, with: "100 g")
        replace(app.textFields["nutrition热量"].firstMatch, with: "130")
        app.buttons["saveMeal"].tap()
        XCTAssertTrue(app.staticTexts["界面测试备选餐"].waitForExistence(timeout: 5))
        app.tabBars.buttons["工作区"].tap()
        app.buttons["newPage"].tap()
        replace(app.textFields["pageTitle"], with: "界面测试笔记")
        let editor = app.textViews["pageBody"]
        editor.tap(); editor.typeText("这是界面验证，不代表真实训练或饮食建议。")
        app.buttons["savePage"].tap()
        XCTAssertTrue(app.staticTexts["界面测试笔记"].waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.staticTexts["界面测试训练"].waitForExistence(timeout: 5))
        app.staticTexts["界面测试训练"].firstMatch.tap()
        XCTAssertEqual(app.textFields["重量"].firstMatch.value as? String, "40")
        XCTAssertEqual(app.textFields["次数"].firstMatch.value as? String, "8")
        XCTAssertTrue(app.buttons["completeSet1"].firstMatch.label.contains("已完成"))
        XCTAssertTrue(app.staticTexts["exertionValue1"].firstMatch.label.contains("8 / 10"))
        XCTAssertEqual(app.textFields["setNotes1"].firstMatch.value as? String, "大腿前侧发力，最后两次吃力")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["饮食"].tap()
        app.staticTexts["界面测试备选餐"].firstMatch.tap()
        XCTAssertEqual(app.segmentedControls["mealStatus"].buttons["备选"].isSelected, true)
        XCTAssertEqual(app.textFields["nutrition热量"].firstMatch.value as? String, "130")
        XCTAssertEqual(app.textFields["nutrition蛋白质"].firstMatch.value as? String, "")
        XCTAssertEqual(app.textFields["nutrition蛋白质"].firstMatch.placeholderValue, "未知")
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "饮食记录"; attachment.lifetime = .keepAlways; add(attachment)
    }
    func replace(_ field: XCUIElement, with value: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let current = field.value as? String, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(value)
    }
    func contentFrame(in app: XCUIApplication, excludingAction: String? = nil) -> CGRect {
        var frame = app.frame.insetBy(dx: 4, dy: 4)
        let navigation = app.navigationBars.firstMatch
        if navigation.exists { let bottom = navigation.frame.maxY + 4; frame = CGRect(x: frame.minX, y: max(frame.minY, bottom), width: frame.width, height: max(1, frame.maxY - max(frame.minY, bottom))) }
        for blocker in [app.tabBars.firstMatch, app.keyboards.firstMatch] where blocker.exists && blocker.isHittable {
            let bottom = min(frame.maxY, blocker.frame.minY - 4)
            frame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(1, bottom - frame.minY))
        }
        for id in ["workoutFromPlan", "saveTrainingProgram", "finishTemplateSelection"] where id != excludingAction {
            let action = app.buttons[id]
            if action.exists && action.isHittable {
                frame.size.height = max(1, min(frame.maxY, action.frame.minY - 8) - frame.minY)
            }
        }
        return frame
    }
    func safelyHittable(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let viewport = contentFrame(in: app, excludingAction: element.identifier), frame = element.frame
        return frame.width > 0 && frame.height > 0 && frame.minY >= viewport.minY && frame.maxY <= viewport.maxY
    }
    func scrollContent(in app: XCUIApplication, down: Bool) {
        var viewport = contentFrame(in: app)
        let content = app.scrollViews.firstMatch
        if content.exists {
            let clipped = viewport.intersection(content.frame)
            if !clipped.isNull && !clipped.isInfinite && clipped.width > 20 && clipped.height > 50 { viewport = clipped }
        }
        // The redesigned primary action is pinned above the tab bar. Start drags in
        // scrollable content, while keeping the full contentFrame for hit assertions.
        for identifier in ["workoutFromPlan", "newMeal", "saveTrainingProgram", "finishTemplateSelection"] {
            let action = app.buttons[identifier]
            if action.exists && action.isHittable {
                let bottom = min(viewport.maxY, action.frame.minY - 12)
                viewport.size.height = max(1, bottom - viewport.minY)
            }
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // 短拖动避免较矮的记录切换控件在导航栏和底栏之间来回越过。
        let upper = origin.withOffset(CGVector(dx: viewport.midX - app.frame.minX, dy: viewport.minY + viewport.height * 0.25 - app.frame.minY))
        let lower = origin.withOffset(CGVector(dx: viewport.midX - app.frame.minX, dy: viewport.minY + viewport.height * 0.75 - app.frame.minY))
        if down { upper.press(forDuration: 0.01, thenDragTo: lower) }
        else { lower.press(forDuration: 0.01, thenDragTo: upper) }
    }
    /// 记录在「我的」页里：切到「我的」，滚到记录类型并选好。
    func openRecords(_ app: XCUIApplication, _ filter: String) {
        app.tabBars.buttons["我的"].tap()
        let picker = app.segmentedControls["recordFilter"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        // 切回「我的」会保留滚动位置，控件可能在上方或下方，按实际位置定位。
        reveal(picker, in: app); picker.buttons[filter].tap()
    }
    func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            if safelyHittable(element, in: app) { return }
            let exists = element.exists
            let viewport = contentFrame(in: app, excludingAction: exists ? element.identifier : nil)
            // 横向滚动的一行（如力竭指数）：先左右滑到可见，再处理上下。
            if exists, element.frame.minY >= viewport.minY, element.frame.maxY <= viewport.maxY,
               element.frame.minX < viewport.minX || element.frame.maxX > viewport.maxX {
                let rows = app.scrollViews.containing(NSPredicate(format: "identifier == %@", element.identifier)).allElementsBoundByIndex
                if let row = rows.filter({ $0.frame.height < viewport.height * 0.5 }).min(by: { $0.frame.height < $1.frame.height }) {
                    if element.frame.minX < viewport.minX { row.swipeRight() } else { row.swipeLeft() }
                    continue
                }
            }
            scrollContent(in: app, down: exists && element.frame.minY < viewport.minY)
        }
        XCTAssertTrue(safelyHittable(element, in: app), "控件未完整进入导航栏和底栏之间的可点区域。")
    }
    /// Only expand the data editor when the selected group is still in its standby phase.
    private func openSetForEntry(_ number: Int, in app: XCUIApplication) {
        let quick = app.buttons["quickEditSet\(number)"].firstMatch
        if !quick.exists {
            let completion = app.buttons["completeSet\(number)"].firstMatch
            if completion.exists { return }
            // Advancing into the next set waits for the completion animation.
            guard quick.waitForExistence(timeout: 3) else { return }
        }
        reveal(quick, in: app); quick.tap()
    }

    private func exertionDial(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "exertionDial\(number)").firstMatch
    }

    private func chooseExertion(_ level: Int, number: Int = 1, in app: XCUIApplication) {
        let dial = exertionDial(number, in: app)
        reveal(dial, in: app)
        let angle = (Double(level) / 10 - 0.5) * .pi
        let point = CGVector(dx: 0.5 + sin(angle) * 44 / 116, dy: (59 - cos(angle) * 44) / 66)
        dial.coordinate(withNormalizedOffset: point).tap()
    }

    private func choosePlanDay(_ title: String, in app: XCUIApplication) {
        app.buttons["trainingDayOverview"].firstMatch.tap()
        let button = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier CONTAINS %@ AND label CONTAINS %@",
                                                      "overviewDay", "Exercise", title)).firstMatch
        reveal(button, in: app); button.tap()
    }

    private func captureEditorial(_ title: String, in app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
    }

    private func openReviewEditor(in app: XCUIApplication) {
        let options = app.buttons["workoutReviewOptions"]
        XCTAssertTrue(options.waitForExistence(timeout: 5)); options.tap()
        app.buttons["editWorkoutRecord"].firstMatch.tap()
    }

    private func leaveWorkoutReview(in app: XCUIApplication) {
        let review = app.navigationBars["训练回顾"]
        XCTAssertTrue(review.waitForExistence(timeout: 5)); review.buttons.firstMatch.tap()
    }

    private func confirmPlannedStart(in app: XCUIApplication) {
        let confirm = app.buttons["confirmStartWorkout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5)); confirm.tap()
    }
    private func dismissWorkoutSummary(in app: XCUIApplication) {
        let done = app.buttons["dismissWorkoutSummary"]
        XCTAssertTrue(done.waitForExistence(timeout: 5)); done.tap()
    }
    func testPreparedTrainingAndEquipmentRecognition() throws {
        try XCTSkipIf(true, "历史 Agent 界面已移除；当前简化流程使用 testSimpleTrainingFlow 验证。")
        struct TestConnection: Decodable {
            var baseURL: String, code: String
            var trainingTitle: String?
            var photoWorkoutTitle: String?
            var equipmentFixtureID: String?
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))
        let config = try JSONDecoder().decode(TestConnection.self, from: Data(contentsOf: url))
        try XCTSkipIf(config.code.isEmpty || config.trainingTitle == nil, "没有本次训练体验联调资料。")
        let title = try XCTUnwrap(config.trainingTitle), fixture = try XCTUnwrap(config.equipmentFixtureID)
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code, "-bojiEquipmentFixtureID", fixture]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 30))
        app.staticTexts[title].firstMatch.tap()
        XCTAssertTrue(app.buttons["startPlannedWorkout"].waitForExistence(timeout: 8))
        app.buttons["startPlannedWorkout"].tap()
        openSetForEntry(1, in: app)
        reveal(app.textFields["重量"].firstMatch, in: app)
        XCTAssertEqual(app.textFields["重量"].firstMatch.value as? String, "40")
        XCTAssertEqual(app.textFields["次数"].firstMatch.value as? String, "8")
        replace(app.textFields["重量"].firstMatch, with: "45")
        replace(app.textFields["次数"].firstMatch, with: "10")
        app.buttons["完成输入"].tap()
        chooseExertion(8, in: app)
        app.buttons["addSetNotes1"].firstMatch.tap()
        replace(app.textFields["setNotes1"].firstMatch, with: "这是体验验证，不代表真实训练感受。")
        app.buttons["完成输入"].tap()
        openSetForEntry(1, in: app)
        reveal(app.buttons["completeSet1"].firstMatch, in: app)
        app.buttons["completeSet1"].firstMatch.tap()
        let prepared = XCTAttachment(screenshot: app.screenshot()); prepared.name = "Agent 安排后逐组完成"; prepared.lifetime = .keepAlways; add(prepared)
        app.buttons["saveWorkout"].tap()
        app.buttons["newWorkout"].tap()
        replace(app.textFields["workoutTitle"], with: try XCTUnwrap(config.photoWorkoutTitle))
        app.buttons["完成输入"].tap()
        reveal(app.buttons["addExerciseFromPhoto"], in: app)
        app.buttons["addExerciseFromPhoto"].tap()
        if app.buttons["identifyEquipmentWithAgent"].waitForExistence(timeout: 8) && !app.staticTexts["equipmentAgentResult"].exists {
            reveal(app.buttons["identifyEquipmentWithAgent"], in: app)
            app.buttons["identifyEquipmentWithAgent"].tap()
        }
        XCTAssertTrue(app.staticTexts["equipmentAgentResult"].waitForExistence(timeout: 180))
        let photo = XCTAttachment(screenshot: app.screenshot()); photo.name = "器械铭牌照片真实 Agent 匹配"; photo.lifetime = .keepAlways; add(photo)
        reveal(app.buttons["equipmentMatch_machine-chest-press"], in: app)
        app.buttons["equipmentMatch_machine-chest-press"].tap()
        XCTAssertTrue(app.staticTexts["selectedExerciseName"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["selectedExerciseName"].firstMatch.label, "坐姿推胸")
        app.buttons["saveWorkout"].tap()
        app.terminate()
    }
    func testModelRoutingAndSetFeedback() throws {
        try XCTSkipIf(true, "历史 Agent 界面已移除；当前简化流程使用 testSimpleTrainingFlow 验证。")
        struct TestConnection: Decodable { var baseURL: String, code: String, modelTrainingTitle: String? }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))
        let config = try JSONDecoder().decode(TestConnection.self, from: Data(contentsOf: url))
        try XCTSkipIf(config.code.isEmpty || config.modelTrainingTitle == nil, "没有本次模型分档联调资料。")
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        app.tabBars.buttons["训练"].tap()
        XCTAssertTrue(app.staticTexts[config.modelTrainingTitle!].firstMatch.waitForExistence(timeout: 30))
        app.buttons["askAgent"].firstMatch.tap()
        reveal(app.staticTexts["modelSuggestion"], in: app)
        XCTAssertTrue(app.staticTexts["modelSuggestion"].label.contains("5.6 Terra"))
        app.buttons["取消"].tap()
        app.tabBars.buttons["工作区"].tap()
        reveal(app.buttons["askAgent"].firstMatch, in: app)
        app.buttons["askAgent"].firstMatch.tap()
        reveal(app.staticTexts["modelSuggestion"], in: app)
        XCTAssertTrue(app.staticTexts["modelSuggestion"].label.contains("6.1 Sol"))
        app.buttons["取消"].tap()
        app.tabBars.buttons["训练"].tap()
        app.staticTexts[config.modelTrainingTitle!].firstMatch.tap()
        reveal(app.buttons["askSet1"].firstMatch, in: app)
        app.buttons["askSet1"].firstMatch.tap()
        reveal(app.staticTexts["modelSuggestion"], in: app)
        XCTAssertTrue(app.staticTexts["modelSuggestion"].label.contains("5.6 Luna"))
        app.buttons["modelPicker"].tap()
        app.buttons["6.1 Sol"].firstMatch.tap()
        XCTAssertFalse(app.staticTexts["modelSuggestion"].exists)
        app.buttons["modelPicker"].tap()
        app.buttons["自动选择"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["modelSuggestion"].label.contains("5.6 Luna"))
        let chooser = XCTAttachment(screenshot: app.screenshot()); chooser.name = "三档模型与逐组默认 Luna"; chooser.lifetime = .keepAlways; add(chooser)
        app.buttons["submitTask"].tap()
        XCTAssertTrue(app.staticTexts["agentResult"].firstMatch.waitForExistence(timeout: 180))
        XCTAssertEqual(app.staticTexts["taskModel"].label, "5.6 Luna")
        XCTAssertTrue(app.staticTexts["setNextStep"].exists)
        let feedback = XCTAttachment(screenshot: app.screenshot()); feedback.name = "真实 Luna 逐组反馈"; feedback.lifetime = .keepAlways; add(feedback)
        app.terminate()
    }
    func testMobileCodexConversation() throws {
        try XCTSkipIf(true, "历史 Agent 界面已移除；当前简化流程使用 testSimpleTrainingFlow 验证。")
        struct TestConnection: Decodable { var baseURL: String, code: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ValidationConnection", withExtension: "json"))
        let config = try JSONDecoder().decode(TestConnection.self, from: Data(contentsOf: url))
        try XCTSkipIf(config.code.isEmpty, "没有本次联调的一次性配对码。")
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-bojiServiceURL", config.baseURL, "-bojiPairCode", config.code]
        app.launch()
        // The simulator connection is isolated from the user's workspace.
        app.tabBars.buttons["工作区"].tap()
        app.buttons["newPage"].tap()
        replace(app.textFields["pageTitle"], with: "手机协作接口测试")
        replace(app.textViews["pageBody"], with: "这是接口测试，不代表真实训练或饮食建议。")
        app.swipeUp()
        XCTAssertTrue(app.buttons["askPage"].waitForExistence(timeout: 8))
        app.buttons["askPage"].tap()
        app.buttons["clearTaskPrompt"].tap()
        replace(app.textViews["taskPrompt"], with: "接口测试：只修改本次关联页面，在正文末尾追加一行：手机协作验证完成。保留其他内容，不制定训练饮食建议。最终回复必须包含手机协作验证完成，不需要追问。")
        XCTAssertTrue(app.buttons["submitTask"].isEnabled, "资料服务尚未配对。")
        app.buttons["submitTask"].tap()
        let firstResult = app.staticTexts.matching(identifier: "agentResult").matching(NSPredicate(format: "label CONTAINS %@", "手机协作验证完成")).firstMatch
        XCTAssertTrue(firstResult.waitForExistence(timeout: 180))
        replace(app.textFields["followupPrompt"], with: "继续接口测试：只在同一页面正文末尾再追加一行：追问验证完成。不要重复之前的行。保存后最终回复必须包含追问验证完成，不需要提问。")
        app.buttons["sendFollowup"].tap()
        let secondResult = app.staticTexts.matching(identifier: "agentResult").matching(NSPredicate(format: "label CONTAINS %@", "追问验证完成")).firstMatch
        XCTAssertTrue(secondResult.waitForExistence(timeout: 180))
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "手机到 Codex 真实任务与追问"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
