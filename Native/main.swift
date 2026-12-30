import AppKit
import WebKit
import UniformTypeIdentifiers

final class App: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate, NSWindowDelegate {
    #if INTEGRATION
    let testing = true
    var test: IntegrationTest?
    #else
    let testing = false
    #endif
    lazy var defaults = testing ? UserDefaults(suiteName: "local.FloatingNote.test." + UUID().uuidString)! : .standard
    var library: Library!
    var window: PaperWindow!
    var page: PaperView!
    var status: NSStatusItem!
    var ready = false
    var pinned = true
    var autoHide = true
    var fold = true
    var surface: PaperSurface!
    var inPanel = false
    var popup: String?
    var expanded: NSRect?
    private var pointerTimer: Timer?
    private var hovering = false
    private var edgeArmed = true
    private var planeHitArea: CGPath?
    private var canReverse = false
    private var holdUntil: TimeInterval = 0
    private var motionID = 0
    private(set) var targetHidden: Bool?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var pinMenu: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let root = testing ? FileManager.default.temporaryDirectory.appendingPathComponent("FloatingNote-" + UUID().uuidString) :
                try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("FloatingNote", isDirectory: true)
            library = try Library(at: root)
            _ = try library.read()
        } catch { fatalRead(error); return }
        defaults.register(defaults: ["pinned": true, "autoHide": true, "fold": true])
        pinned = defaults.bool(forKey: "pinned")
        autoHide = defaults.bool(forKey: "autoHide")
        fold = defaults.bool(forKey: "fold")
        let edge = Edge(rawValue: defaults.string(forKey: "edge") ?? "") ?? .free
        var area = NSScreen.main!.visibleFrame
        var rect = NSRect(x: area.maxX - 452, y: area.maxY - 598, width: 416, height: 540)
        if let saved = defaults.string(forKey: "frame") {
            let last = NSRectFromString(saved)
            if let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(NSPoint(x: last.midX, y: last.midY)) }) {
                area = screen.visibleFrame
            }
            rect = last
        }

        window = PaperWindow(contentRect: PaperWindow.bounded(rect, by: area, edge: edge),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "浮笺"
        window.edge = edge
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.animationBehavior = .utilityWindow
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.onMoveFinished = { [weak self] dropped in
            guard let self else { return }
            self.persistWindow()
            if dropped && self.autoHide { self.fly(hide:true, dropped:true) }
        }
        window.onPlaneClick = { [weak self] in self?.fly(hide:false) }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(library, forURLScheme: "fuasset")
        config.userContentController.add(self, name: "note")
        page = PaperView(frame: NSRect(origin: .zero, size: window.frame.size), configuration: config)
        page.setValue(false, forKey: "drawsBackground")
        page.underPageBackgroundColor = .clear
        page.navigationDelegate = self
        page.hoverChanged = { [weak self] value in self?.hover(value) }
        page.filesDropped = { [weak self] urls, point in self?.include(urls, point: point) }
        page.registerForDraggedTypes(page.registeredDraggedTypes + [.fileURL])
        surface = PaperSurface(frame:page.frame)
        surface.addSubview(page)
        window.contentView = surface
        makeMenus()
        loadPage()
        #if INTEGRATION
        test = IntegrationTest(self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.test?.fail("启动测试超时") }
        #endif
    }

    func loadPage() {
        ready = false
        let url = Bundle.main.url(forResource: "index", withExtension: "html")!
        page.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func fatalRead(_ error: Error) {
        ready = false
        if testing { fputs("FAIL: \(error)\n", stderr); exit(1) }
        let alert = NSAlert(error: error)
        alert.informativeText += "\n无法载入数据，未覆盖原文件。\n" + (library?.root.path ?? "")
        alert.runModal()
        NSApp.terminate(nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        expand()
        loadPage()
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let mainURL = Bundle.main.url(forResource: "index", withExtension: "html")
        decisionHandler(action.request.url == mainURL && action.navigationType == .other ? .allow : .cancel)
    }

    func send(_ type: String, _ data: Payload = [:]) {
        guard ready else { return }
        page.callAsyncJavaScript("return window.fromMac(type, data)", arguments: ["type":type, "data":data],
                                 in: nil, in: .page) { [weak self] result in
            if case .failure(let error) = result {
                NSLog("浮笺：%@", String(describing: error))
                #if INTEGRATION
                self?.test?.fail("页面通信失败 \(error)")
                #else
                if let self, !self.window.isVisible && type == "init" { self.fatalRead(error) }
                #endif
            }
        }
    }
    func toast(_ text: String) { send("toast", ["text": text]) }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let request = message.body as? Payload, let action = request["type"] as? String else { return }
        do {
            switch action {
            case "ready":
                let saved = try library.read()
                ready = true
                var data = settings
                if let saved { data["state"] = saved }
                data["testing"] = testing
                send("init",data)
            case "started":
                if let plane = request["plane"] as? Payload,
                   let points = plane["points"] as? [[Double]], points.count >= 3,
                   points.allSatisfy({ $0.count == 2 }), let stroke = plane["stroke"] as? Double {
                    let path = CGMutablePath()
                    path.addLines(between: points.map { CGPoint(x: $0[0], y: $0[1]) })
                    path.closeSubpath()
                    let rim = path.copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 1)
                    planeHitArea = path.union(rim)
                }
                #if INTEGRATION
                window.orderBack(nil)
                test?.start()
                #else
                show()
                #endif
            case "save":
                if autoHide && !overWindow && !window.compact { holdUntil = now + 1.1 }
                if let state = request["state"] as? Payload {
                    try library.save(state)
                    send("saved")
                }
            case "pin": togglePin()
            case "dock":
                if let raw = request["edge"] as? String, let edge = Edge(rawValue: raw) { dock(edge) }
            case "autoHide": autoHide.toggle(); persistWindow()
            case "fold": fold.toggle(); persistWindow()
            case "landed":
                if let token = request["token"] as? Int { land(token) }
            case "popup":
                popup = request["id"] as? String
            case "hide": hide()
            case "pasteMarkdown":
                if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                    send("markdown", ["text":text])
                } else { toast("剪贴板中没有文字") }
            case "pickImage": pick(true)
            case "pickFile": pick(false)
            case "pasteFile":
                if let name = request["name"] as? String, let base64 = request["base64"] as? String,
                   let data = Data(base64Encoded: base64) {
                    let asset = try library.store(name: name, image: nil) { try data.write(to: $0) }
                    send("insert", ["assets": [asset]])
                }
            case "openURL":
                if let href = request["href"] as? String, let url = URL(string: href),
                   ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") {
                    if !NSWorkspace.shared.open(url) { toast("无法打开链接") }
                }
            case "reveal", "openAsset":
                if let id = request["id"] as? String {
                    let url = try library.locate(id)
                    let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
                    if action == "reveal" || type?.conforms(to: .executable) == true || type?.conforms(to: .script) == true {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else if !NSWorkspace.shared.open(url) { toast("找不到适用的应用程序") }
                }
            case "export":
                if let markdown = request["text"] as? String, let name = request["name"] as? String { export(markdown, name) }
            case "error":
                let error = request["text"] as? String ?? "未知错误"
                NSLog("浮笺：%@", error)
                #if INTEGRATION
                test?.fail(error)
                #endif
                if !window.isVisible { fatalRead(NoteError(error)) }
            default: break
            }
        } catch {
            if action == "ready" { fatalRead(error) }
            else if action == "save" { send("saveError", ["message": error.localizedDescription]) }
            else { toast(error.localizedDescription) }
        }
    }

    var settings: Payload {
        ["pinned": pinned, "edge":window.edge.rawValue, "autoHide":autoHide,
         "compact":window.compact, "moving":window.moving, "fold":fold, "hover":overWindow]
    }
    var overWindow: Bool { window.frame.contains(window.pointerLocation()) }
    func persistWindow() {
        defaults.set(pinned, forKey: "pinned")
        defaults.set(autoHide, forKey: "autoHide")
        defaults.set(fold, forKey: "fold")
        defaults.set(NSStringFromRect(expanded ?? window.frame), forKey: "frame")
        defaults.set(window.edge.rawValue, forKey: "edge")
        refreshWindow()
        updateAutoHide()
    }
    func refreshWindow() {
        hovering = overWindow
        window.level = pinned || window.compact || window.moving ? .floating : .normal
        pinMenu?.state = pinned ? .on : .off
        send("window", settings)
    }
    func dock(_ edge: Edge) {
        expand()
        let area = window.nearestScreen(to: NSPoint(x:window.frame.midX, y:window.frame.midY)).visibleFrame
        var frame = window.frame
        if edge == .free && window.edge != .free { frame.origin.x += window.edge == .left ? 48 : -48 }
        window.edge = edge
        window.setFrame(PaperWindow.bounded(frame, by: area, edge: edge), display: true)
        persistWindow()
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard let window else { return }
        expand()
        dock(window.edge)
    }

    func hover(_ inside: Bool) {
        // Expanded notes track toolbar visibility on either edge. Only the
        // free-floating sheet uses hover to change its background opacity.
        guard !window.compact, !window.moving else { return }
        if hovering != inside {
            hovering = inside
            send("hover", ["inside": inside])
        }
    }

    // Use the same bounds for the resting plane and its edge trigger,
    // including the period when the full-size window is still folding.
    private var planeFrame: NSRect {
        if window.compact { return window.frame }
        let full = window.frame
        let x = window.edge == .left ? full.minX : full.maxX - 42
        return NSRect(x:x, y:full.midY.rounded()-22, width:42, height:44)
    }

    private var edgeContact: (onEdge: Bool, byPlane: Bool) {
        let tag = planeFrame
        let display = window.nearestScreen(to: NSPoint(x:tag.midX,y:tag.midY)).frame
        let p = window.pointerLocation()
        let gap = window.edge == .right ? display.maxX - p.x : p.x - display.minX
        let onEdge = display.contains(p) && gap >= 0 && gap <= 3
        // Canvas y points down. The left-hand plane mirrors the right-hand one.
        let local = CGPoint(x: window.edge == .right ? p.x - tag.midX : tag.midX - p.x,
                            y: tag.midY - p.y)
        let onPlane = tag.contains(p) && planeHitArea?.contains(local) == true
        let besidePlane = onEdge && p.y >= tag.minY && p.y < tag.maxY
        return (onEdge, onPlane || besidePlane)
    }

    func updateAutoHide() {
        guard window.isVisible, autoHide, window.edge != .free else {
            pointerTimer?.invalidate()
            pointerTimer = nil
            if window.compact || window.moving { expand() }
            return
        }
        if pointerTimer == nil {
            let timer = Timer(timeInterval: 0.055, repeats: true) { [weak self] _ in
                self?.checkDockPointer()
            }
            timer.tolerance = 0.009
            RunLoop.main.add(timer, forMode: .common)
            pointerTimer = timer
        }
    }

    private func checkDockPointer() {
        guard window.isVisible, window.edge != .free, autoHide else { updateAutoHide(); return }
        let (onEdge, byPlane) = edgeContact
        let inside = overWindow
        if !byPlane { edgeArmed = true }
        if window.compact || targetHidden == true {
            if (byPlane && edgeArmed) || (targetHidden == true && canReverse && inside && !onEdge) {
                fly(hide:false)
            }
            return
        }
        guard !window.moving else { return }
        if inside { holdUntil = 0 }
        // A vertical macOS Dock can separate the screen edge from the note.
        if byPlane && !inside { holdUntil = now + 0.85 }
        guard !inside, !byPlane, now >= holdUntil, !window.dragging, !inPanel,
              popup != "link", popup != "notes", NSEvent.pressedMouseButtons == 0 else { return }
        fly(hide:true)
    }

    private func fly(hide: Bool, dropped: Bool = false) {
        guard window.edge != .free, autoHide, !inPanel, targetHidden != hide,
              window.compact != hide || window.moving else { return }
        if hide {
            edgeArmed = !edgeContact.byPlane
            canReverse = !dropped && !overWindow
        } else {
            restoreFrame()
        }
        targetHidden = hide
        motionID += 1
        let token = motionID
        window.moving = true
        window.hasShadow = false
        window.level = .floating
        // Do not block clicks in the space being vacated by the sheet.
        window.ignoresMouseEvents = hide
        let duration = fold ? 600 : 165
        send("motion", ["hide":hide, "token":token, "fold":fold, "duration":duration])
        // WebKit may suspend requestAnimationFrame when a Space is occluded.
        DispatchQueue.main.asyncAfter(deadline:.now() + Double(duration)/1000 + 0.32) { [weak self] in
            self?.land(token)
        }
    }

    private func land(_ token: Int) {
        guard motionID == token, let hide = targetHidden else { return }
        targetHidden = nil
        window.moving = false
        if hide {
            let full = window.frame
            expanded = full
            let tag = planeFrame
            surface.parkedPageFrame = NSRect(origin:NSPoint(x:full.minX-tag.minX,y:full.minY-tag.minY),size:full.size)
            window.compact = true
            window.setFrame(tag,display:true)
            page.frame = surface.parkedPageFrame!
        } else {
            holdUntil = overWindow ? 0 : now + 0.85
        }
        window.ignoresMouseEvents = false
        window.hasShadow = !hide
        refreshWindow()
    }

    private func restoreFrame() {
        if let frame = expanded {
            expanded = nil
            window.compact = false
            surface.parkedPageFrame = nil
            window.setFrame(frame, display:true)
            page.frame = surface.bounds
        }
    }

    // Explicit show, undock and display reconfiguration cancel any in-flight
    // completion so an older animation cannot shrink a newly visible note.
    func expand() {
        guard window.compact || window.moving else { return }
        motionID += 1
        targetHidden = nil
        window.moving = false
        restoreFrame()
        window.ignoresMouseEvents = false
        window.hasShadow = true
        refreshWindow()
    }

    func include(_ urls: [URL], image: Bool? = nil, point: NSPoint? = nil) {
        var assets: [Payload] = []
        for url in urls {
            do { assets.append(try library.attach(url, image: image)) }
            catch { toast(error.localizedDescription) }
        }
        guard !assets.isEmpty else { return }
        var data: Payload = ["assets":assets]
        if let p = point { data["x"] = p.x; data["y"] = page.isFlipped ? p.y : page.bounds.height - p.y }
        send("insert",data)
    }

    func pick(_ image: Bool) {
        let panel = NSOpenPanel()
        panel.title = image ? "插入图片" : "插入附件"
        panel.prompt = "插入"
        panel.allowsMultipleSelection = true
        if image { panel.allowedContentTypes = [.image] }
        inPanel = true
        panel.beginSheetModal(for: window) { [self] answer in
            if answer == .OK { include(panel.urls, image: image) }
            inPanel = false
            updateAutoHide()
        }
    }
    func export(_ text: String, _ name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = String(name.prefix(70)).replacingOccurrences(of: "/", with: "-") + ".md"
        panel.prompt = "导出"
        inPanel = true
        panel.beginSheetModal(for: window) { [self] answer in
            if answer == .OK, let url = panel.url {
                do { try library.exportMarkdown(text, to: url); toast("已导出 Markdown") }
                catch { toast(error.localizedDescription) }
            }
            inPanel = false
            updateAutoHide()
        }
    }

    @objc func pasteContent() {
        let board = NSPasteboard.general
        let files = PaperView.files(board)
        if !files.isEmpty { include(files); return }
        if board.string(forType: .string) == nil, let image = NSImage(pasteboard: board),
           let pixels = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: pixels),
           let png = bitmap.representation(using: .png, properties: [:]) {
            do {
                let asset = try library.store(name: "粘贴的图片.png", image: true) { try png.write(to: $0) }
                send("insert", ["assets":[asset]])
            } catch { toast(error.localizedDescription) }
            return
        }
        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
    }

    func show() {
        expand()
        holdUntil = now + 1.3
        refreshWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(page)
        updateAutoHide()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard ready && !testing else { return .terminateNow }
        page.callAsyncJavaScript("return window.fromMac('flush', {})", arguments: [:], in: nil, in: .page) { result in
            do {
                if let state = try result.get() as? Payload { try self.library.save(state) }
                sender.reply(toApplicationShouldTerminate:true)
            } catch {
                let alert = NSAlert(error:error)
                alert.informativeText = "退出前无法确认最新内容已保存。"
                alert.addButton(withTitle:"返回便签")
                alert.addButton(withTitle:"仍然退出")
                sender.reply(toApplicationShouldTerminate:alert.runModal() == .alertSecondButtonReturn)
            }
        }
        return .terminateLater
    }

    @objc func toggleWindow() {
        if window.isVisible && !window.compact && !window.moving { hide() } else { show() }
    }
    @objc func hide() { send("dismiss"); window.orderOut(nil); updateAutoHide() }
    @objc func togglePin() { pinned.toggle(); persistWindow() }
    @objc func runCommand(_ item: NSMenuItem) {
        if !window.isVisible || window.compact || window.moving { show() }
        if let command = item.representedObject as? String { send("command", ["id": command]) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func applicationDidUnhide(_ notification: Notification) {
        if window != nil { updateAutoHide() }
    }
    func windowDidResignKey(_ notification: Notification) {
        if !inPanel && popup != nil { send("dismiss") }
        updateAutoHide()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }

    func makeMenus() {
        let menu = NSMenu()
        func submenu(_ name: String) -> NSMenu {
            let item = menu.addItem(withTitle: name, action:nil, keyEquivalent:"")
            let sub = NSMenu(title:name)
            item.submenu = sub
            return sub
        }
        @discardableResult func item(_ sub: NSMenu, _ name: String, _ key: String, _ action: Selector, _ target: AnyObject? = nil, _ shift: Bool = false) -> NSMenuItem {
            let entry = sub.addItem(withTitle:name, action:action, keyEquivalent:key)
            entry.target = target
            if shift { entry.keyEquivalentModifierMask = [.command, .shift] }
            return entry
        }
        func command(_ sub: NSMenu, _ name: String, _ key: String, _ id: String, _ shift: Bool = false) {
            item(sub,name,key,#selector(runCommand(_:)),self,shift).representedObject = id
        }
        let app = submenu("浮笺")
        item(app,"关于浮笺","",#selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        item(app,"隐藏浮笺","h",#selector(NSApplication.hide(_:)))
        item(app,"退出浮笺","q",#selector(NSApplication.terminate(_:)))
        let file = submenu("便签")
        command(file,"新建便签","n","new")
        command(file,"查找便签","f","notes")
        command(file,"导出 Markdown…","s","export",true)
        file.addItem(.separator())
        item(file,"收起窗口","w",#selector(hide),self)
        let edit = submenu("编辑")
        command(edit,"撤销","z","undo")
        command(edit,"重做","z","redo",true)
        edit.addItem(.separator())
        for (name,key,selector) in [("剪切","x","cut:"),("拷贝","c","copy:"),("全选","a","selectAll:")] {
            item(edit,name,key,Selector((selector)))
        }
        item(edit,"粘贴","v",#selector(pasteContent),self)
        item(edit,"粘贴并匹配样式","v",#selector(NSTextView.pasteAsPlainText(_:)),nil,true)
        let format = submenu("格式")
        command(format,"粗体","b","bold")
        command(format,"斜体","i","italic")
        command(format,"下划线","u","underline")
        command(format,"删除线","x","strike",true)
        command(format,"待办事项","9","taskList",true)
        command(format,"插入链接…","k","link")
        command(format,"插入图片…","","image")
        command(format,"插入文件…","","file")
        let view = submenu("窗口")
        pinMenu = item(view,"始终置顶","p",#selector(togglePin),self,true)
        command(view,"外观…",",","theme")
        NSApp.mainMenu = menu
        if !testing {
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            status.button?.image = NSImage(systemSymbolName:"note.text", accessibilityDescription:"浮笺")
            status.button?.toolTip = "浮笺 · 显示 / 收起"
            status.button?.target = self
            status.button?.action = #selector(toggleWindow)
        }
    }
}

let application = NSApplication.shared
let delegate = App()
application.delegate = delegate
application.setActivationPolicy(delegate.testing ? .accessory : .regular)
application.run()
