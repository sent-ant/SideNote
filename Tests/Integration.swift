import AppKit
import ImageIO
import WebKit

@MainActor
final class IntegrationTest {
    unowned let app: App
    init(_ app: App) { self.app = app }
    let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build")
    func start() {
        Task { @MainActor in
            do { try await run() } catch { fail(String(reflecting: error)) }
        }
    }
    func fail(_ msg: String) { fputs("FAIL: \(msg)\n", stderr); exit(1) }
    func check(_ valid: Bool, _ description: String) throws {
        if !valid { throw NoteError(description) }
        print("PASS", description)
    }
    func wait(_ milliseconds: Int = 150) async throws {
        try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }
    @discardableResult func js(_ body: String) async throws -> Any? {
        try await app.page.callAsyncJavaScript("""
        const t=window.testing, e=t.editor, $=s=>document.querySelector(s), hit=s=>{
          const button=$(s)
          if (!button) throw Error('找不到控件 '+s)
          button.click()
        }
        const assert=(boolean,label)=>{ if (!boolean) throw Error(label); }
        \(body)
        """, arguments: [:], in: nil, contentWorld: .page)
    }
    func snapshot(_ name: String) async throws {
        try await wait(295)
        let image = try await app.page.takeSnapshot(configuration: nil)
        let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
        try bitmap.representation(using:.png, properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
    }
    func captureFlight() async throws {
        let url = output.appendingPathComponent("纸飞机预览.gif")
        let gif = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 30, nil)!
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        try await js("document.documentElement.dataset.edge='right'")
        let size = app.page.bounds.size
        for n in 0..<30 {
            let step = min(n,30-n)
            try await js("t.flight.sample(\(step)/15, true, \(n > 15))")
            try await wait(65)
            let pic = try await app.page.takeSnapshot(configuration:nil)
            let bitmap = CGContext(data:nil, width:Int(size.width)+40,height:Int(size.height)+80,
                bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            bitmap.setFillColor(NSColor(srgbRed:0.85,green:0.89,blue:0.93,alpha:1).cgColor)
            bitmap.fill(CGRect(x:0,y:0,width:bitmap.width,height:bitmap.height))
            bitmap.setShadow(offset:CGSize(width:0,height:-5),blur:15,color:NSColor.black.withAlphaComponent(0.15).cgColor)
            bitmap.interpolationQuality = .high
            bitmap.draw(pic.cgImage(forProposedRect:nil,context:nil,hints:nil)!,in:CGRect(origin:CGPoint(x:40,y:40),size:size))
            let frame = bitmap.makeImage()!
            let delay: Double = n == 0 ? 1.1 : (n == 15 ? 0.8 : 0.04)
            CGImageDestinationAddImage(gif,frame,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:delay]] as CFDictionary)
            if [2,4,6,9,12,15,18,21,24,27].contains(n) {
                let data = NSBitmapImageRep(cgImage:frame).representation(using:.png,properties:[:])!
                try data.write(to:output.appendingPathComponent("PreviewFrame-\(n).png"))
            }
        }
        try check(CGImageDestinationFinalize(gif),"折纸与飞行预览")
        try await js("t.flight.settle(false);document.documentElement.dataset.edge='free'")
    }
    func run() async throws {
        let w = app.window!
        let bounds = w.screen!.visibleFrame
        let nearRight = NSEvent.mouseLocation.x > bounds.midX
        w.setFrameOrigin(NSPoint(x:nearRight ? bounds.minX+20 : bounds.maxX-436, y:bounds.maxY-580))
        try await wait()
        app.hover(true)
        try await snapshot("Preview")
        if ProcessInfo.processInfo.environment["FLIGHT_FRAMES"] != nil { try await captureFlight() }
        let initial = try app.library.read()
        try check((initial?["notes"] as? [Payload])?.count == 1, "本地首次启动与数据落盘")
        try await js("""
        assert($('#progress').textContent==='1 / 3','初始进度')
        document.querySelectorAll('input[type=checkbox]')[1].click()
        assert($('#progress').textContent==='2 / 3','勾选进度')
        hit('#theme')
        """)
        try await snapshot("Preferences")
        try await js("""
        hit('[data-cmd="theme:sky"]')
        hit('[data-cmd="transparent"]')
        t.run('dismiss')
        document.querySelector('#paper').style.transition="none";window.fromMac('hover',{inside:false})
        """)
        try await wait(30)
        try await js("""
        assert(getComputedStyle($('#paper')).opacity==='0','静置全透明 '+getComputedStyle($('#paper')).opacity+' '+document.documentElement.className)
        assert(getComputedStyle($('.tiptap')).opacity==='1','文字不透明')
        window.fromMac('hover',{inside:true})
        """)
        try await wait(30)
        try await js("""
        assert(getComputedStyle($('#paper')).opacity==='1','悬停时显现')
        hit('#new')
        $('#title').value='待办测试'
        $('#title').dispatchEvent(new Event('input'))
        t.editor.commands.insertContent('书签')
        t.editor.commands.setTextSelection({from:1,to:3})
        hit('#bold');hit('#italic');hit('#strike')
        hit('#color');hit('[data-cmd="fg:#3e935d"]')
        hit('#color');hit('[data-cmd="bg:#c2defd"]')
        assert(['bold','italic','strike','textStyle','highlight'].every(n=>t.editor.isActive(n)),'文字格式')
        hit('#taskList')
        assert(t.editor.isActive('taskItem'),'待办列表 '+t.editor.getHTML()+JSON.stringify(t.editor.state.selection.toJSON()))
        hit('#link')
        $('#href').value='example.com'
        $('#linkForm').requestSubmit()
        assert($('.tiptap a')?.href==='https://example.com/','链接')
        """)
        try await wait()
        try await js("""
        assert(t.note.title==='待办测试','标题')
        t.run('copy'); assert(t.state.notes.length===3,'复制')
        t.run('trash'); assert(t.state.notes.some(n=>n.removed),'删除')
        hit('#notes'); hit('[data-cmd=bin]'); hit('#results button')
        assert(!t.state.notes.some(n=>n.removed),'恢复')
        t.run('load:'+t.state.notes[1].id)
        assert(t.editor.getHTML().includes('example.com'),'切换后内容保持')
        t.editor.commands.focus('end')
        """)
        try await wait()
        try check((try app.library.read()?["notes"] as? [Payload])?.count == 3, "编辑、颜色、链接、待办、回收及恢复")
        let src = output.appendingPathComponent("Preview.png")
        let temp = app.library.root.appendingPathComponent("测试 文件.txt")
        try "你好".write(to:temp,atomically:true,encoding:.utf8)
        app.include([src,temp])
        try await wait(380)
        let markdown = try await js("""
        assert($('.tiptap img')?.naturalWidth>0,'本地图片预览 '+e.getHTML())
        assert($('.attachment b')?.textContent==='测试 文件.txt','文件插入 '+e.getHTML())
        return e.getMarkdown()
        """) as! String
        print("导出内容", markdown)
        let dest = app.library.root.appendingPathComponent("测试.md")
        try app.library.exportMarkdown(markdown, to:dest)
        let md = try String(contentsOf:dest,encoding:.utf8)
        try check(!md.contains("fuasset:") && md.contains(".png") && md.contains(".txt"),"Markdown 导出与两个附件")
        try await snapshot("Attachment")
        try await js("""
        hit('#new')
        const ed=t.editor
        ed.commands.setContent('- [ ] 新任务\\n- [x] 已完成\\n\\n**粗体** 和 ~~划去~~',{contentType:'markdown'})
        assert($('#progress').textContent==='1 / 2' && $('.tiptap strong') && $('.tiptap s'),'Markdown 解析')
        """)
        try await js("""
        const type=s=>{
          for(const ch of s){
            const {from,to}=e.state.selection
            const handled=e.view.someProp('handleTextInput',f=>f(e.view,from,to,ch,()=>e.state.tr.insertText(ch,from,to)))
            if(!handled) e.view.dispatch(e.state.tr.insertText(ch))
          }
        }
        for (const [input,selector] of [
          ['[] 便签','input[type=checkbox]'], ['- [ ] 明天','input[type=checkbox]'], ['- [x] 处理来信','li[data-checked=true]'],
          ['# 标题','h1'],['- 清单','ul'],['**重要**','strong'],['*倾斜*','em'],['~~删除~~','s'],['==高亮==','mark']
        ]) {
          e.commands.clearContent()
          type(input)
          assert($('.tiptap '+selector),'快捷输入 '+input+' 得到 '+e.getHTML())
        }
        """)
        print("PASS Markdown 输入规则、中文文字与快捷标记")
        try await js("""
        e.commands.clearContent()
        e.commands.focus()
        """)
        try await wait()
        try await js("""
        document.execCommand('insertText',false,'在中文输入框里写下的字')
        await new Promise(resolve=>setTimeout(resolve,150))
        assert(e.getText().includes('写下的字'),'原生文本事件 '+e.getHTML()+' '+document.activeElement.outerHTML.slice(0,300))
        e.commands.selectAll()
        """)
        let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11)!
        try check(NSApp.mainMenu!.performKeyEquivalent(with:ev),"⌘B 快捷键路由")
        try await wait()
        try await js("""
        assert($('.tiptap strong'),'快捷键粗体')
        t.run('undo')
        assert(!$('.tiptap strong'),'撤销')
        t.run('redo')
        assert($('.tiptap strong'),'重做')
        """)
        try await js("""
        e.commands.clearContent()
        window.fromMac('markdown',{text:'**说明**\\n\\n- [ ] 任务\\n\\n![图](photo.jpg)'})
        assert($('.tiptap strong') && $('.tiptap input') && e.getText().includes('photo.jpg'),'粘贴 Markdown '+e.getHTML())
        """)
        let area=w.screen!.visibleFrame
        try check(PaperWindow.snap(NSRect(x: area.minX+15, y: area.midY, width:360,height:350),in:area) == .left &&
                  PaperWindow.snap(NSRect(x: area.maxX-370,y:area.midY,width:360,height:350),in:area) == .right,"拖动吸附范围")
        // Send the same window events as a header drag and let the real
        // run-loop timer decide when to collapse. Do not call collapse/expand.
        w.setFrameOrigin(NSPoint(x:area.midX-w.frame.width/2, y:w.frame.minY))
        var pointer = NSPoint(x:w.frame.minX+160, y:w.frame.maxY-26)
        w.pointerLocation = { pointer }
        func dragEvent(_ type: NSEvent.EventType) {
            let event = NSEvent.mouseEvent(with:type, location:w.convertPoint(fromScreen:pointer),
                modifierFlags:[], timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:w.windowNumber, context:nil, eventNumber:0, clickCount:1, pressure:1)!
            w.sendEvent(event)
        }
        func waitForCompact(_ compact:Bool) async throws {
            for _ in 0..<35 {
                if !w.moving && w.compact == compact { return }
                try await wait(70)
            }
            throw NoteError("等待侧边状态超时 compact=\(compact) edge=\(w.edge) popup=\(app.popup ?? "无") frame=\(w.frame)")
        }
        let display = w.screen!.frame
        try await js("""
        $('#paper').style.removeProperty('transition')
        hit('#theme')
        const hover=$('[data-range=hoverOpacity]')
        hover.value=45
        hover.dispatchEvent(new Event('input'))
        t.run('dismiss')
        window.fromMac('hover',{inside:false})
        """)
        try await wait(320)
        try await js("""
        assert(getComputedStyle($('#paper')).opacity==='0','贴边前自由悬浮静置透明')
        t.opacityTrace={left:0,right:0,moving:0,failures:[]}
        const record=()=>{
          const edge=document.documentElement.dataset.edge
          if (edge!=='free') {
            const paper=getComputedStyle($('#paper')).opacity
            const sheet=getComputedStyle($('#sheet')).opacity
            if (paper!=='1' || sheet!=='1') t.opacityTrace.failures.push([edge,paper,sheet])
            t.opacityTrace[edge]++
            if (document.documentElement.classList.contains('moving')) t.opacityTrace.moving++
          }
          t.frame=requestAnimationFrame(record)
        }
        record()
        """)
        try check(app.autoHide && app.fold, "默认自动收起和折纸动画")
        dragEvent(.leftMouseDown)
        pointer.x = area.maxX - w.frame.width - 21 + 160
        dragEvent(.leftMouseDragged)
        let dropTime = ProcessInfo.processInfo.systemUptime
        dragEvent(.leftMouseUp)
        try check(w.edge == .right && w.frame.maxX == area.maxX && app.targetHidden == true,
                  "拖到右侧立即起飞，不等鼠标移出")
        let full = w.frame
        try await wait(270)
        try await js("assert(document.documentElement.classList.contains('moving'),'折叠中'); assert($('#sheet').style.transform.length>0,'折叠变换')")
        try await waitForCompact(true)
        let elapsed = ProcessInfo.processInfo.systemUptime - dropTime
        print("折纸耗时",elapsed)
        try check(elapsed < 0.91 && elapsed > 0.53, "直接播放折叠动画，无额外等待")
        try check(w.frame.width == 42 && w.frame.maxX == area.maxX && w.frame.height == 44,"停靠在右侧")
        try check(app.page.frame.size == full.size && app.page.frame.maxX == 42,"收起时编辑器宽高不变")
        let visible = app.page.visibleRect
        print("可见区域",visible)
        try check(visible.width == 42 && visible.height == 44, "窗口只保留小飞机的区域")
        let config = WKSnapshotConfiguration()
        config.rect = visible
        try await wait()
        let parked = try await app.page.takeSnapshot(configuration:config)
        try NSBitmapImageRep(data:parked.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("Edge.png"))
        pointer = NSPoint(x:w.frame.midX,y:w.frame.midY)
        try await wait(220)
        try check(w.compact && !w.moving,"只经过小飞机不触发")
        func checkParked(_ location: NSPoint, _ label: String) async throws {
            pointer = location
            try await wait(180)
            try check(w.compact && !w.moving, label)
        }
        let rightTag = w.frame
        try await checkParked(NSPoint(x:display.maxX-1,y:area.minY+18), "屏幕右下方不触发")
        try await checkParked(NSPoint(x:display.maxX-1,y:rightTag.maxY+1), "右侧飞机上方不触发")
        try await checkParked(NSPoint(x:display.maxX-1,y:rightTag.minY-1), "右侧飞机下方不触发")
        try await checkParked(NSPoint(x:display.maxX-5,y:rightTag.midY), "离屏幕边缘 5 点不触发")
        try await checkParked(NSPoint(x:display.maxX,y:rightTag.midY), "相邻显示器的起点不触发")
        for other in NSScreen.screens where other.frame != display {
            try await checkParked(NSPoint(x:other.frame.maxX-1,y:other.frame.midY), "另一块显示器边缘不触发")
        }
        pointer = NSPoint(x:display.maxX-1,y:rightTag.maxY-2)
        try await wait(190)
        try check(app.targetHidden == false && w.frame == full, "右侧飞机旁的屏幕边缘触发展开")
        pointer = NSPoint(x:full.midX,y:full.midY)
        try await waitForCompact(false)
        try check(w.frame == full && app.page.frame.origin == .zero,"展开还原位置和尺寸")
        try await js("assert($('.tiptap strong') && $('.tiptap input'),'收起后编辑内容保留')")
        pointer.x = area.midX
        try await wait(230)
        try check(app.targetHidden == true,"鼠标离开开始折叠")
        pointer = NSPoint(x:display.maxX-1,y:full.midY+80)
        try await wait(110)
        try check(app.targetHidden == true,"折叠中路过其他边缘位置不会触发反向播放")
        pointer.x = full.midX
        try await waitForCompact(false)
        try await wait(730)
        try check(!w.compact && !w.moving,"中途返回平滑展开，过期回调不会收起")
        try await js("hit('#dock');hit('[data-cmd=autoHide]')")
        try await wait()
        pointer.x = area.midX
        try await wait(810)
        try check(!app.autoHide && !w.compact && !app.defaults.bool(forKey:"autoHide"),"关闭自动收起后不收起")
        try await js("""
        for(const inside of [true,false]){
          window.fromMac('hover',{inside})
          assert(getComputedStyle($('#paper')).opacity==='1','关闭自动收起后贴边仍为实底')
          assert(!$('#paper').getAnimations().length,'贴边不产生透明度过渡')
        }
        """)
        pointer.x = full.midX
        try await js("hit('#dock');hit('[data-cmd=autoHide]')")
        try await wait()
        try check(app.autoHide && app.popup == nil,"重新开启自动收起并关闭菜单")
        try await js("hit('#dock');hit('[data-cmd=fold]')")
        try await wait(180)
        try check(!app.fold && !app.defaults.bool(forKey:"fold"), "关掉纸飞机动画并记住选择")
        // A change of key window can dismiss a popup between test steps.
        try await js("if ($('#layer').hidden) hit('#dock')")
        let slideTime = ProcessInfo.processInfo.systemUptime
        try await js(#"hit('[data-cmd="dock:left"]')"#)
        try await waitForCompact(true)
        let slide = ProcessInfo.processInfo.systemUptime - slideTime
        print("侧滑耗时",slide)
        try check(w.edge == .left && w.frame.minX == area.minX && slide < 0.49,"左侧快速侧滑入位")
        try await checkParked(NSPoint(x:display.minX+1,y:w.frame.maxY+1), "左侧飞机上方不触发")
        try await checkParked(NSPoint(x:display.minX+1,y:w.frame.minY-1), "左侧飞机下方不触发")
        pointer = NSPoint(x:display.minX+1,y:w.frame.minY+1)
        try await waitForCompact(false)
        try check(w.frame.width == full.width,"左侧飞机旁边触发展开")
        try await js("hit('#dock');hit('[data-cmd=fold]')")
        try await wait()
        pointer.x = area.midX
        try await waitForCompact(true)
        try await wait()
        try check(app.popup == nil && app.fold,"菜单不会阻止左侧折叠")
        pointer = NSPoint(x:w.frame.midX,y:w.frame.midY)
        dragEvent(.leftMouseDown)
        dragEvent(.leftMouseUp)
        try await waitForCompact(false)
        try check(w.frame.width == full.width,"直接点击飞机仍能展开")
        pointer.x = w.frame.midX
        try await js("""
        cancelAnimationFrame(t.frame)
        const trace=t.opacityTrace
        assert(trace.left && trace.right && trace.moving>5, '采样不足 '+JSON.stringify(trace))
        assert(!trace.failures.length,'贴边时纸面应逐帧保持不透明 '+JSON.stringify(trace))
        assert(t.state.prefs.opacity===0 && t.state.prefs.hoverOpacity===45,'保留悬浮透明度偏好')
        """)
        print("PASS 左右吸附、折叠展开及侧滑时，逐帧检查纸面不透明")
        app.dock(.free)
        pointer.x = area.midX
        try await wait(900)
        try check(!w.compact,"自由悬浮时不收起")
        try await js("""
        window.fromMac('hover',{inside:false})
        await new Promise(resolve=>setTimeout(resolve,310))
        assert(getComputedStyle($('#paper')).opacity==='0','恢复静置透明')
        window.fromMac('hover',{inside:true})
        await new Promise(resolve=>setTimeout(resolve,310))
        assert(Math.abs(Number(getComputedStyle($('#paper')).opacity)-0.45)<0.001,'恢复鼠标移入时的不透明度')
        """)
        print("PASS 拖回自由悬浮保留静置 0% 和鼠标移入 45%")
        w.pointerLocation = { NSEvent.mouseLocation }
        app.togglePin()
        try check(w.level == .normal,"取消置顶")
        app.togglePin()
        try check(w.level == .floating,"开启置顶")
        let rect=PaperWindow.bounded(NSRect(x:-501,y:-400,width:300,height:101),by:area,edge:.free)
        try check(area.contains(rect) && rect.width == 348 && rect.height == 330, "屏幕范围与最小尺寸")
        w.setFrame(rect,display:true)
        try await js("t.run('load:'+t.state.notes.at(-1).id);t.run('theme')")
        try await snapshot("Small")
        try await js("""
        assert($('#tools').scrollWidth<=$('#tools').offsetWidth,'工具栏可见')
        assert($('#menu').scrollWidth<=$('#menu').offsetWidth,'外观菜单可见')
        """)
        try await wait()
        let flushed = try await js("return window.fromMac('flush',{})")
        try check((flushed as? Payload)?["current"] as? String != nil, "退出前最后一次保存")
        let reopened = try Library(at:app.library.root)
        try check((try reopened.read()?["notes"] as? [Payload])?.count == 4,"重新读取本地便签")
        try FileManager.default.removeItem(at:app.library.root)
        print("ALL PASS")
        exit(0)
    }
}
