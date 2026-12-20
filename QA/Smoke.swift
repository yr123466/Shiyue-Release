import XCTest

final class Smoke: XCTestCase {
    func testReaderJourney() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-autoUpdates","NO"]
        app.launch()
        func capture(_ name: String) {
            Thread.sleep(forTimeInterval:0.75)
            let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func tap(_ text: String) throws {
            let button = app.buttons[text].firstMatch
            guard button.waitForExistence(timeout:8) else {
                capture("failure")
                print(app.debugDescription.prefix(5000))
                throw NSError(domain:"Missing button " + text,code:1)
            }
            button.tap()
        }
        let addButton = app.buttons["导入书籍"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout:30))
        capture("01-Shelf")
        try tap("书库")
        XCTAssertTrue(app.buttons["未读"].firstMatch.waitForExistence(timeout:8))
        capture("01-Library")
        try tap("阅读")
        try tap("导入书籍")
        XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout:8))
        capture("02-Import")
        for provider in ["百度网盘","阿里云盘","夸克网盘","WebDAV"] {
            let matches = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",provider))
            XCTAssertTrue(matches.firstMatch.exists,provider)
        }
        try tap("关闭")
        let book = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "渡口来信")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout:8))
        book.tap()
        XCTAssertTrue(app.buttons["退出阅读"].waitForExistence(timeout:10))
        capture("03-Reader")
        try tap("添加书签")
        XCTAssertTrue(app.buttons["移除书签"].waitForExistence(timeout:5))
        try tap("下一页")
        XCTAssertTrue(app.staticTexts["第二章 一张船票"].waitForExistence(timeout:8))
        capture("04-Next")
        try tap("退出阅读")
        XCTAssertTrue(book.waitForExistence(timeout:10))
        app.terminate()
        app.launch()
        XCTAssertTrue(book.waitForExistence(timeout:15))
        book.tap()
        XCTAssertTrue(app.staticTexts["第二章 一张船票"].waitForExistence(timeout:10))
        try tap("上一页")
        XCTAssertTrue(app.buttons["移除书签"].waitForExistence(timeout:8))
        try tap("排版")
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout:8))
        capture("05-Type")
        try tap("完成")
        try tap("退出阅读")
        try tap("我的")
        capture("06-Settings")
        try tap("备份与恢复")
        try tap("保存备份到本机")
        try tap("保存")
        let backup = app.buttons.matching(NSPredicate(format:"label ENDSWITH %@",".shiyue")).firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout:10))
        let rows = app.buttons.matching(NSPredicate(format:"label ENDSWITH %@",".shiyue"))
        let before = rows.count
        let selected = backup.label
        backup.tap()
        try tap("取消")
        XCTAssertEqual(rows.count,before)
        backup.tap()
        try tap("合并恢复")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "已恢复，书库中有")).firstMatch.waitForExistence(timeout:12))
        capture("07-Restored")
        try tap("好")
        XCTAssertTrue(app.buttons["好"].firstMatch.waitForNonExistence(timeout:8))
        XCTAssertEqual(rows.count,before)
        let control = app.buttons["备份操作"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout:8))
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:8))
        control.tap()
        try tap("删除备份")
        try tap("取消")
        XCTAssertEqual(rows.count,before)
        control.tap()
        try tap("删除备份")
        try tap("删除")
        XCTAssertTrue(app.buttons[selected].firstMatch.waitForNonExistence(timeout:8))
        XCTAssertEqual(rows.count,before-1)
        capture("08-Deleted")
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeUp()
        try tap("作者与致谢")
        for name in ["亦然","ℳ꧔ꦿ 悟静 ꧔ꦿ᭄ℳ","亦安知"] {
            XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout:8))
        }
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label == %@", "问题反馈")).firstMatch.exists)
        XCTAssertFalse(app.descendants(matching:.any).matching(NSPredicate(format:"label MATCHES %@",".*[0-9]{8,}.*")).firstMatch.exists)
        capture("09-Credits")
        try tap("赞赏拾阅")
        XCTAssertTrue(app.staticTexts["谢谢你喜欢拾阅"].waitForExistence(timeout:8))
        capture("10-Thanks")
    }

    func testReadingStatistics() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-autoUpdates","NO"]
        app.launch()
        let me = app.tabBars.buttons["我的"].firstMatch
        XCTAssertTrue(me.waitForExistence(timeout:25))
        me.tap()
        let stats = app.buttons.matching(NSPredicate(format:"label CONTAINS '阅读统计'")).firstMatch
        XCTAssertTrue(stats.waitForExistence(timeout:15))
        stats.tap()
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '今日阅读'")).firstMatch.waitForExistence(timeout:15))
        let week = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        week.name = "Reading-Week"
        week.lifetime = .keepAlways
        add(week)
        let month = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '阅读日历'")).firstMatch
        if !month.exists || !month.isHittable { app.swipeUp() }
        XCTAssertTrue(month.waitForExistence(timeout:10))
        let calendar = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        calendar.name = "Reading-Month"
        calendar.lifetime = .keepAlways
        add(calendar)
    }

    func testSystemPickerAndSharedFolder() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-autoUpdates","NO"]
        app.launch()
        func shot(_ name:String) {
            Thread.sleep(forTimeInterval:1)
            let image = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        func press(_ title:String) throws {
            let control = app.buttons[title].firstMatch
            guard control.waitForExistence(timeout:18) else {
                shot("Missing-" + title)
                print(app.debugDescription.prefix(7000))
                throw NSError(domain:"Button unavailable " + title,code:1)
            }
            control.tap()
        }
        let files = app.collectionViews["File View"].firstMatch
        func document(_ prefix:String) -> XCUIElement {
            files.cells.matching(NSPredicate(format:"label BEGINSWITH %@",prefix)).firstMatch
        }
        func openDocument(_ cell:XCUIElement, expecting title:String, reopen:String) throws {
            XCTAssertTrue(cell.waitForExistence(timeout:30))
            XCTAssertTrue(cell.wait(for:\.isHittable,toEqual:true,timeout:12))
            // In icon view the cell center falls between the thumbnail and its caption.
            // Hit the file thumbnail, not the editable name or the app behind Files.
            for attempt in 0..<3 {
                if !files.exists { break }
                if attempt == 2 {
                    // The system picker runs out of process. Recreate it when
                    // it stays on the same folder after two file selections.
                    shot("Picker-Retry-" + title)
                    let cancel = app.buttons.matching(NSPredicate(format:"label == '取消' OR label == 'Cancel'")).firstMatch
                    XCTAssertTrue(cancel.waitForExistence(timeout:5))
                    cancel.tap()
                    XCTAssertTrue(files.waitForNonExistence(timeout:10))
                    try press(reopen)
                    XCTAssertTrue(cell.waitForExistence(timeout:30))
                    XCTAssertTrue(cell.wait(for:\.isHittable,toEqual:true,timeout:12))
                }
                let icon = cell.images.firstMatch
                if attempt == 1 {
                    // Use screen coordinates if Files has rebuilt the thumbnail
                    // while XCUI was resolving the accessibility hierarchy.
                    let bounds = cell.frame
                    let y = bounds.height > 100 ? bounds.minY + 0.28 * bounds.height : bounds.midY
                    app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:bounds.midX,dy:y)).tap()
                } else if icon.exists && !icon.frame.isEmpty {
                    icon.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
                } else {
                    let fraction:CGFloat = cell.frame.height > 100 ? 0.25 : 0.5
                    cell.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:fraction)).tap()
                }
                if app.buttons[title].firstMatch.waitForExistence(timeout:6) { return }
                guard files.exists else { break }
                for label in ["Open","打开"] {
                    let button = app.buttons[label].firstMatch
                    if button.exists && button.isHittable && button.isEnabled { button.tap(); return }
                }
            }
        }
        try press("导入书籍")
        try press("local.single")
        let txt = document("LocalReaderQA")
        if !txt.waitForExistence(timeout:10) {
            print(app.debugDescription.prefix(5000))
            for label in ["Browse","浏览","On My iPhone","我的 iPhone","拾阅","Shiyue"] {
                if txt.exists { break }
                let node = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",label)).firstMatch
                if node.waitForExistence(timeout:1), node.isHittable { node.tap(); Thread.sleep(forTimeInterval:1) }
            }
        }
        shot("07-SystemPicker")
        try openDocument(txt,expecting:"返回书库",reopen:"local.single")
        try press("返回书库")
        let imported = app.buttons.matching(NSPredicate(format:"label CONTAINS 'LocalReaderQA'")).firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout:12))
        imported.tap()
        XCTAssertTrue(app.staticTexts["第一章 你好"].waitForExistence(timeout:10))
        shot("08-ImportedText")
        try press("退出阅读")
        try press("导入书籍")
        try press("local.inbox")
        XCTAssertTrue(app.buttons["返回书库"].waitForExistence(timeout:20))
        shot("09-SharedFolder")
        try press("返回书库")
        for title in ["潮汐","notes","letter"] {
            let book = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", title)).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout:12),title)
        }
        let epub = app.buttons.matching(NSPredicate(format:"label CONTAINS '潮汐'")).firstMatch
        epub.tap()
        XCTAssertTrue(app.staticTexts["清晨"].waitForExistence(timeout:10))
        shot("10-ImportedEPUB")
        try press("退出阅读")
        try press("我的")
        try press("备份与恢复")
        try press("保存备份到本机")
        try press("保存")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label ENDSWITH %@",".shiyue")).firstMatch.waitForExistence(timeout:15))
        try press("从文件恢复")
        let picked = document("拾阅备份-")
        XCTAssertTrue(picked.waitForExistence(timeout:30))
        shot("11-BackupPicker")
        try openDocument(picked,expecting:"合并恢复",reopen:"从文件恢复")
        try press("合并恢复")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "已恢复，书库中有")).firstMatch.waitForExistence(timeout:12))
        shot("12-Restored")
        try press("好")
        XCTAssertTrue(app.buttons["好"].firstMatch.waitForNonExistence(timeout:8))
    }

    func testUpdateReminder() throws {
        continueAfterFailure = false
        // The simulator bundle is build 1. This integration check exercises the real public release.
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-autoUpdates","YES","-deferredUntil","0"]
        app.launch()
        let later = app.buttons["稍后"].firstMatch
        if !later.waitForExistence(timeout:27) {
            app.tabBars.buttons["我的"].firstMatch.tap()
            app.buttons["检查更新"].firstMatch.tap()
            let failed = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "检查失败")).firstMatch
            if failed.waitForExistence(timeout:3) { throw XCTSkip(failed.label) }
            XCTFail("公开库已有比模拟器更新的构建，未出现更新弹窗")
            return
        }
        let download = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "下载 IPA")).firstMatch
        XCTAssertTrue(download.isHittable)
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = "Update"
        shot.lifetime = .keepAlways
        add(shot)
        later.tap()
        XCTAssertTrue(later.waitForNonExistence(timeout:5))
        app.tabBars.buttons["我的"].firstMatch.tap()
        let updates = app.buttons["检查更新"].firstMatch
        XCTAssertTrue(updates.waitForExistence(timeout:8))
        updates.tap()
        let check = app.buttons["立即检查更新"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout:8))
        check.tap()
        XCTAssertTrue(later.waitForExistence(timeout:22))
        later.tap()
    }
}

extension Smoke {
    func testTabletReading() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-autoUpdates","NO"]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        func capture(_ title:String) {
            Thread.sleep(forTimeInterval:0.8)
            let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            shot.name = title
            shot.lifetime = .keepAlways
            add(shot)
        }
        func press(_ name:String) throws {
            let element = app.buttons[name].firstMatch
            guard element.waitForExistence(timeout:15) else {
                capture("missing-" + name)
                print(app.debugDescription.prefix(6000))
                throw NSError(domain:"Missing button " + name,code:2)
            }
            element.tap()
        }
        func page(_ i:Int) -> XCUIElement {
            app.descendants(matching:.any).matching(identifier:"reader.page.\(i)").firstMatch
        }
        try press("导入书籍")
        try press("local.inbox")
        try press("返回书库")
        let book = app.buttons.matching(NSPredicate(format:"label CONTAINS '海边札记'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout:15))
        book.tap()
        try press("排版")
        try press("杏白")
        try press("完成")
        XCTAssertTrue(page(0).waitForExistence(timeout:12))
        capture("iPad-Portrait")
        XCTAssertFalse(page(1).exists)
        XCTAssertGreaterThanOrEqual(page(0).frame.minX,0)
        XCTAssertLessThanOrEqual(page(0).frame.maxX,app.frame.width)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(page(1).waitForExistence(timeout:12))
        capture("iPad-Spread")
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"reader.overflow").firstMatch.exists)
        let left = (page(0).value as? String) ?? page(0).label
        let right = (page(1).value as? String) ?? page(1).label
        XCTAssertTrue((left+right).contains("第5天。早晨六点"),"两页应包含完整、连续的原文")
        XCTAssertLessThan(page(0).frame.maxX,page(1).frame.minX)
        XCTAssertGreaterThanOrEqual(page(0).frame.minX,0)
        XCTAssertLessThanOrEqual(page(1).frame.maxX,app.frame.width)
        try press("下一页")
        XCTAssertTrue(page(2).waitForExistence(timeout:10))
        try press("上一页")
        XCTAssertTrue(page(0).waitForExistence(timeout:10))
        try press("本书摘抄")
        capture("iPad-Sidebar")
        XCTAssertTrue(app.buttons["收起摘抄"].waitForExistence(timeout:12))
        XCTAssertFalse(page(1).exists)
        try press("收起摘抄")
        XCTAssertTrue(page(1).waitForExistence(timeout:10))
        // The iPad tab bar also exposes a hidden button named 摘抄. Only
        // a menu item in the active UITextView can capture the selected text.
        func selectText(_ command:String, y:CGFloat, screenshot:String) throws {
            let item = app.descendants(matching:.menuItem).matching(NSPredicate(format:"label == %@", command)).firstMatch
            for x:CGFloat in [0.30,0.21,0.36] {
                let point = page(0).coordinate(withNormalizedOffset:CGVector(dx:x,dy:y))
                point.press(forDuration:1.25)
                if item.waitForExistence(timeout:4),item.isHittable {
                    capture(screenshot)
                    item.tap()
                    return
                }
            }
            capture("missing-" + command)
            throw NSError(domain:"Missing selection menu " + command,code:3)
        }
        try selectText("摘抄",y:0.114,screenshot:"iPad-Selection")
        try press("本书摘抄")
        XCTAssertTrue(app.buttons["摘抄操作"].firstMatch.waitForExistence(timeout:10))
        capture("iPad-Saved")
        try press("收起摘抄")
        XCTAssertTrue(page(1).waitForExistence(timeout:10))
        try selectText("跨页选文",y:0.588,screenshot:"iPad-Selection2")
        try press("延至下页")
        capture("iPad-Extended")
        try press("reader.saveExpanded")
        XCTAssertTrue(app.buttons["reader.saveExpanded"].waitForNonExistence(timeout:8))
        try press("本书摘抄")
        XCTAssertTrue(app.buttons["收起摘抄"].waitForExistence(timeout:8))
        capture("iPad-Notes")
        XCTAssertEqual(app.buttons.matching(identifier:"摘抄操作").count,2)
        try press("收起摘抄")
        try press("语音朗读")
        XCTAssertTrue(app.buttons["从当前位置朗读"].waitForExistence(timeout:12))
        capture("iPad-Narrate")
        try press("完成")
        try press("退出阅读")
        let notebookTab = app.buttons["摘抄"].firstMatch
        XCTAssertTrue(notebookTab.waitForExistence(timeout:12))
        notebookTab.tap()
        XCTAssertTrue(app.buttons["摘抄操作"].firstMatch.waitForExistence(timeout:10))
        XCTAssertEqual(app.buttons.matching(identifier:"摘抄操作").count,2)
        capture("iPad-Notebook")
        app.terminate()
        app.launch()
        XCTAssertTrue(notebookTab.waitForExistence(timeout:12))
        notebookTab.tap()
        XCTAssertTrue(app.buttons["摘抄操作"].firstMatch.waitForExistence(timeout:10))
        XCTAssertEqual(app.buttons.matching(identifier:"摘抄操作").count,2)
    }
}
