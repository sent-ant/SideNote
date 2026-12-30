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
    func taskEditing() async throws {
        try await js("""
        const set = text => e.commands.setContent(text, {contentType:'markdown'})
        const caret = (text, offset=text.length) => {
          let pos
          e.state.doc.descendants((n,p)=>{ if(n.isText && n.text===text) pos=p+offset })
          assert(pos!=null, '定位待办 '+text+' '+e.getHTML())
          e.commands.setTextSelection(pos)
        }
        const dom=e.view.dom
        const enter = (shiftKey=false) => dom.dispatchEvent(new KeyboardEvent('keydown',
          {key:'Enter',code:'Enter',bubbles:true,cancelable:true,shiftKey}))
        const paragraph = (isComposing=false) => dom.dispatchEvent(new InputEvent('beforeinput',
          {inputType:'insertParagraph',bubbles:true,cancelable:true,isComposing}))
        const boxes=()=>dom.querySelectorAll('input[type=checkbox]').length
        const depth=()=>e.state.selection.$from.depth
        set('- [x] 取快递')
        caret('取快递')
        assert(!enter() && boxes()===2 && $('#progress').textContent==='1 / 2','已完成项后新增未勾选项')
        assert(!enter() && !e.isActive('taskItem') && boxes()===1,'空行回车退出待办')
        assert(paragraph(),'普通段落交给原生编辑器')
        set('- [ ] 计划\\n  - [x] 整理照片\\n  - [ ] 备份')
        caret('整理照片',2)
        assert(!enter() && boxes()===4 && depth()===5,'二级待办中间回车保持层级')
        assert(e.state.selection.$from.parent.textContent==='照片','拆分后文字保留')
        caret('备份')
        assert(!enter(true) && boxes()===4 && dom.querySelector('p br:not(.ProseMirror-trailingBreak)'),'Shift 回车留在同一项')
        set('- [ ] 计划\\n  - [x] 整理照片')
        caret('整理照片')
        dom.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true}))
        assert(paragraph(true) && boxes()===2,'输入法组词期间不追加复选框')
        dom.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,data:'照片'}))
        assert(boxes()===2,'确认候选词不换行')
        // WebKit can send insertParagraph without a handled keydown right after IME input.
        if (enter()) paragraph()
        assert(boxes()===3 && depth()===5 && $('#progress').textContent==='主任务 0 / 1' &&
          $('[data-subtasks]').dataset.subtasks==='1 / 2','中文选字后立即回车追加二级待办 '+e.getHTML())
        assert(!paragraph() && boxes()===3 && depth()===3,'空子项回车回到上一级')
        e.commands.insertContent('明天')
        assert(!paragraph() && boxes()===4 && depth()===3,'原生段落输入也追加同级待办')
        caret('计划')
        assert(!paragraph() && boxes()===5 && depth()===3,'父项末尾回车新增同级待办')
        assert(e.state.doc.firstChild.firstChild.lastChild.type.name==='taskList','原有子项跟随原父项')
        """)
        print("PASS 待办回车、嵌套层级、完成状态、中文输入法和软换行")
    }
    func taskCounts() async throws {
        try await js("""
        const set=text=>e.commands.setContent(text,{contentType:'markdown'})
        const counts=(main,...sub)=>{
          const shown=Array.from(document.querySelectorAll('.tiptap [data-subtasks]'),el=>el.dataset.subtasks)
          assert($('#progress').textContent===main && JSON.stringify(shown)===JSON.stringify(sub),
                 '分级统计 '+$('#progress').textContent+' / '+JSON.stringify(shown)+' '+e.getHTML())
        }
        const click=index=>document.querySelectorAll('.tiptap input[type=checkbox]')[index].click()
        set('- [ ] 行前准备\\n  - [x] 确认天气\\n  - [x] 订车票\\n  - [x] 预订住宿\\n  - [ ] 收拾行李\\n- [ ] 拍摄计划\\n  - [ ] 选机位\\n  - [ ] 查日落时间\\n  - [ ] 规划路线')
        counts('主任务 0 / 2','3 / 4','0 / 3')
        assert(!e.getMarkdown().includes('3 / 4') && !JSON.stringify(t.note.doc).includes('subtasks'),'统计不写入正文和 Markdown')
        click(4)
        counts('主任务 0 / 2','4 / 4','0 / 3')
        click(0)
        counts('主任务 1 / 2','4 / 4','0 / 3')
        assert($('#progress i').style.getPropertyValue('--portion')==='50%','主任务进度环')
        click(6)
        counts('主任务 1 / 2','4 / 4','1 / 3')
        click(6); click(0); click(4)
        counts('主任务 0 / 2','3 / 4','0 / 3')
        $('#title').value='周末出行'
        $('#title').dispatchEvent(new Event('input'))
        t.run('theme:wheat')
        const opacity=$('[data-range=opacity]')
        opacity.value=100
        opacity.dispatchEvent(new Event('input'))
        t.run('dismiss')
        $('#scroll').scrollTop=0
        """)
        app.hover(true)
        try await checkToolbars(true)
        try await snapshot("TaskProgress")
        try await js("""
        t.layout=()=>['#title','#scroll','.tiptap','.tiptap li:last-child'].map(s=>{
          const {x,y,width,height}=$(s).getBoundingClientRect()
          return [x,y,width,height,$(s).scrollTop]
        })
        t.beforeHover=JSON.stringify(t.layout())
        """)
        app.page.hoverChanged?(false)
        try await checkToolbars(false)
        try await snapshot("TaskReading")
        try await js("""
        assert(JSON.stringify(t.layout())===t.beforeHover,'隐藏工具栏时正文保持原位')
        const items=Array.from(document.querySelectorAll('.tiptap li[data-checked]'))
        const text=i=>getComputedStyle(items[i].querySelector('p'))
        const weight=i=>Number(text(i).fontWeight)
        const box=i=>items[i].querySelector('input')
        assert(weight(0)>weight(4) && parseFloat(text(0).fontSize)>parseFloat(text(4).fontSize) &&
               text(0).color!==text(4).color,'主任务突出，子任务字号、字重与颜色降一级')
        assert(+text(1).opacity<+text(4).opacity && text(1).textDecorationLine==='line-through','已完成子任务淡化、划线')
        const childColor=text(4).color
        box(0).click()
        assert(+text(0).opacity<1 && weight(0)===weight(4) && text(0).textDecorationLine==='line-through','完成主任务后取消强调')
        assert(text(4).color===childColor && +text(4).opacity===1 && text(4).textDecorationLine==='none' &&
               +getComputedStyle(items[0]).opacity===1,'完成父项不影响未完成子项')
        box(0).click()
        assert(weight(0)>weight(4) && +text(0).opacity===1,'取消勾选后恢复主任务样式')
        """)
        app.page.hoverChanged?(true)
        try await checkToolbars(true)
        try await js("""
        assert(JSON.stringify(t.layout())===t.beforeHover,'显示工具栏时正文保持原位')
        assert(!e.getMarkdown().includes('**'),'主任务加粗不改变 Markdown 格式')
        t.run('theme:ink')
        const size=$('[data-range=size]')
        for(const pixels of [12,24,16]){
          size.value=pixels
          size.dispatchEvent(new Event('input'))
          const child=$('li li p'), main=$('li p')
          assert(parseFloat(getComputedStyle(child).fontSize)>=12 &&
                 parseFloat(getComputedStyle(main).fontSize)>parseFloat(getComputedStyle(child).fontSize),
                 '缩放后主次清晰且子任务字号不小于 12')
        }
        t.run('dismiss')
        $('#scroll').scrollTop=0
        """)
        try await snapshot("TaskDark")
        print("PASS 工具栏显隐、点按和正文位置，主次任务、完成状态与字号缩放")
        try await js("""
        t.run('theme:sky')
        t.run('transparent')
        t.run('dismiss')
        const set=text=>e.commands.setContent(text,{contentType:'markdown'})
        const top=()=>$('#progress').textContent
        const sub=()=>Array.from(document.querySelectorAll('.tiptap [data-subtasks]'),el=>el.dataset.subtasks).join(',')
        set('- [ ] 任务\\n  - [ ] 子项\\n    - [x] 第三级\\n    - [ ] 另一项\\n  - [x] 第二项\\n\\n正文\\n\\n- [x] 第二组')
        assert(top()==='主任务 1 / 2' && sub()==='1 / 2,1 / 2','三级任务和多组清单 '+e.getHTML())
        const font=s=>getComputedStyle($(s)).fontSize
        assert(font('li li p')===font('li li li p'),'孙任务不逐级缩小')
        document.querySelectorAll('.tiptap input')[3].click()
        assert(top()==='主任务 1 / 2' && sub()==='1 / 2,2 / 2','孙项只更新直接父项')
        set('- [ ] 收纳\\n- [x] 充电器')
        let pos
        e.state.doc.descendants((n,p)=>{if(n.text==='充电器') pos=p})
        e.commands.setTextSelection(pos)
        assert(e.commands.sinkListItem('taskItem') && top()==='主任务 0 / 1' && sub()==='1 / 1','缩进立即重新分组')
        assert(parseFloat(font('li li p'))<parseFloat(font('li p')),'缩进后应用子任务样式')
        assert(e.commands.liftListItem('taskItem') && top()==='1 / 2' && sub()==='','提升后清除子项标记')
        assert(font('li+li p')===font('li p'),'提升后恢复主任务字号')
        e.commands.clearContent()
        assert(top()==='' && sub()==='' && !$('#progress').title,'清空后无残留统计')
        """)
        print("PASS 只统计各级直属任务，支持多组、三级、缩进及恢复单级")
    }
    func checkToolbars(_ visible: Bool) async throws {
        try await wait(235)
        try await js("""
        for (const id of ['#pin','#bold']) {
          const button=$(id), bar=button.closest('header,footer')
          const {x,y,width,height}=button.getBoundingClientRect()
          const hit=button.contains(document.elementFromPoint(x+width/2,y+height/2))
          assert(+getComputedStyle(bar).opacity===Number(\(visible)) && hit===\(visible),
                 id+' 工具栏显示与点击状态应为 \(visible)')
        }
        """)
    }
    func headerLayout() async throws {
        try await js("""
        const rect=s=>$(s).getBoundingClientRect()
        const drag=rect('.drag'), pin=rect('#left #pin'), dock=rect('#right #dock')
        assert(pin.left>=rect('#new').right && pin.right<=drag.left && dock.left>=drag.right,'置顶与吸附按钮分居拖动条两侧')
        assert(drag.left===\(PaperWindow.headerInset) && innerWidth-drag.right===drag.left && drag.width>=30,'拖动条居中并与原生命中区域一致')
        assert(rect('header').width===innerWidth && $('header').scrollWidth<=innerWidth,'顶栏没有溢出')
        """)
    }
    func scrollbars() async throws {
        try await js("""
        const checkScroll = selector => {
          const el=$(selector), css=getComputedStyle(el)
          const border=parseFloat(css.borderLeftWidth)+parseFloat(css.borderRightWidth)
          assert(el.scrollHeight>el.clientHeight && css.overflowY==='auto',selector+' 内容可滚动')
          assert(css.scrollbarWidth==='none' || getComputedStyle(el,'::-webkit-scrollbar').display==='none',
                 selector+' 隐藏滚动条，当前为 '+css.scrollbarWidth)
          assert(el.offsetWidth-el.clientWidth<=border+1,selector+' 右侧不预留滑轨')
          el.scrollTop=el.scrollHeight
          assert(el.scrollTop>0 && Math.abs(el.scrollTop+el.clientHeight-el.scrollHeight)<=1,selector+' 可滚到底部')
          el.scrollTop=0
          assert(el.scrollTop===0,selector+' 可滚回顶部')
        }
        e.commands.setContent('<p>第一段</p>'.repeat(30)+'<p>最后一段</p>')
        checkScroll('#scroll')
        $('#scroll').scrollTop=120
        window.fromMac('hover',{inside:false})
        assert($('#scroll').scrollTop===120,'长便签移出鼠标保持阅读位置')
        window.fromMac('hover',{inside:true})
        assert($('#scroll').scrollTop===120,'长便签移入鼠标保持阅读位置')
        window.fromMac('hover',{inside:false})
        checkScroll('#scroll')
        window.fromMac('hover',{inside:true})
        hit('#notes')
        checkScroll('#results')
        t.run('info')
        checkScroll('#menu')
        t.run('dismiss')
        """)
        print("PASS 长便签、便签列表与菜单隐藏滑轨，仍可上下滚动")
    }
    func typography() async throws {
        try await js("""
        e.commands.setContent('# 周末计划\\n\\n## 出门前\\n\\n- [ ] 整理背包\\n  - [x] 带上相机和镜头\\n  - [ ] 充电宝、雨伞和一件挡风的外套\\n- [ ] 确认路线\\n  - [ ] 在地图上保存沿途的休息点', {contentType:'markdown'})
        const rect = el=>el.getBoundingClientRect()
        const gap = (a,b)=>rect(b).top-rect(a).bottom
        const body=$('.tiptap'), parent=body.querySelector('li')
        const first=parent.querySelector('li'), next=first.nextElementSibling
        const size=parseFloat(getComputedStyle(body).fontSize)
        assert(gap($('h1'),$('h2'))>=size,'一二级标题之间留白')
        assert(gap(parent.querySelector('p'),first)>=.55*size,'父子待办间距')
        assert(rect(first).left-rect(parent).left>=1.8*size,'二级待办缩进')
        assert(gap(parent,parent.nextElementSibling)>gap(first,next),'组间距大于同级间距')
        assert(Math.abs(rect(first.querySelector('label')).height-rect(first.querySelector('p')).height)<1,'复选框与首行对齐')
        $('#scroll').scrollTop=0
        """)
        try await snapshot("Hierarchy")
        print("PASS 一二级标题、嵌套待办的缩进与留白")
    }
    func quickTrash() async throws {
        try await js("""
        hit('#notes')
        const query=$('#query')
        query.value='副本'
        query.dispatchEvent(new Event('input'))
        const other=$('#results [data-remove]').dataset.remove
        const current=t.note
        assert(other!==current.id,'选择未打开的便签')
        $('#results .quick-trash svg').dispatchEvent(new MouseEvent('click',{bubbles:true}))
        assert(t.note===current && t.editor===e && !e.isDestroyed,'删除其他便签不重载编辑器')
        assert(!$('#layer').hidden && $('#query')===query && query.value==='副本' && !$('#results .item'),'保留搜索和列表')
        assert($('[data-cmd=bin] kbd').textContent==='1' && $('#menu h4').textContent.endsWith('2'),'更新便签和废纸篓数量')
        hit('[data-cmd=bin]')
        assert(!$('#results .quick-trash'),'废纸篓只提供恢复')
        hit('#results .item')
        assert(t.note.id===other && !t.note.removed,'通过废纸篓恢复')
        hit('#notes')
        hit('#results .on .quick-trash')
        assert(t.note.id!==other && !t.note.removed && t.state.current===t.note.id,'删除当前便签后切换')
        assert(!$('#layer').hidden && $('#results .on .item').dataset.cmd==='load:'+t.note.id,'当前项高亮保持')
        hit('[data-cmd=bin]'); hit('#results .item')
        t.run('load:'+current.id)
        """)
        print("PASS 从搜索结果删除其他便签和当前便签，保留编辑器、搜索词及恢复入口")
    }
    func lastNote() async throws {
        try await js("""
        if (!$('#layer').hidden) t.run('dismiss')
        hit('#notes')
        assert($('#menu').scrollWidth<=$('#menu').clientWidth,'窄窗便签列表不横向溢出')
        for(let i=0;i<4;i++) hit('#results .quick-trash')
        assert(t.state.notes.filter(n=>!n.removed).length===1 && !t.note.removed && t.editor.isEmpty,'删除最后一张后保留空白便签')
        assert(t.state.current===t.note.id && $('[data-cmd=bin] kbd').textContent==='4','当前便签有效且可找回四张')
        """)
        try await wait()
        let saved = try app.library.read()
        try check((saved?["notes"] as? [Payload])?.filter { $0["removed"] != nil }.count == 4, "删除最后一张后资料库仍可重新载入")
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
        try await headerLayout()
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
        hit('#more')
        assert(!$('#layer').hidden,'打开更多')
        window.fromMac('hover',{inside:false})
        assert($('#layer').hidden && !$('#menu').childElementCount && getComputedStyle($('#paper')).opacity==='0','移出即关闭更多并恢复透明度')
        window.fromMac('hover',{inside:true})
        assert($('#layer').hidden,'返回时不残留菜单')
        hit('#link')
        $('#href').value='https://example.com/draft'
        window.fromMac('hover',{inside:false})
        assert($('#href').value.endsWith('draft') && getComputedStyle($('#paper')).opacity==='1','移出时保留输入中的链接及背景')
        t.run('dismiss')
        window.fromMac('hover',{inside:true})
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
        try await quickTrash()
        try await js("t.editor.commands.focus('end')")
        try await wait()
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
        try await taskEditing()
        try await taskCounts()
        try await typography()
        try await js("hit('#notes')")
        try await snapshot("NoteList")
        try await js("t.run('dismiss')")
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
        var pointer = NSPoint(x:w.frame.midX, y:w.frame.maxY-26)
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
        pointer.x = area.maxX - w.frame.width/2 - 21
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
        func checkParked(_ location: NSPoint, _ label: String) async throws {
            pointer = location
            try await wait(180)
            try check(w.compact && !w.moving, label)
        }
        let rightTag = w.frame
        try await checkParked(NSPoint(x:rightTag.minX+4,y:rightTag.maxY-3), "右侧飞机的透明角落不触发")
        try await checkParked(NSPoint(x:display.maxX-1,y:area.minY+18), "屏幕右下方不触发")
        try await checkParked(NSPoint(x:display.maxX-1,y:rightTag.maxY+1), "右侧飞机上方不触发")
        try await checkParked(NSPoint(x:display.maxX-1,y:rightTag.minY-1), "右侧飞机下方不触发")
        try await checkParked(NSPoint(x:display.maxX-5,y:rightTag.midY), "离屏幕边缘 5 点不触发")
        try await checkParked(NSPoint(x:display.maxX,y:rightTag.midY), "相邻显示器的起点不触发")
        for other in NSScreen.screens where other.frame != display {
            try await checkParked(NSPoint(x:other.frame.maxX-1,y:other.frame.midY), "另一块显示器边缘不触发")
        }
        pointer = NSPoint(x:rightTag.midX-12,y:rightTag.midY+4)
        try await waitForCompact(false)
        try check(w.frame==full, "悬停在右侧机翼直接展开，无需点击或碰屏幕边缘")
        pointer.x = area.midX
        try await waitForCompact(true)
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
        app.page.hoverChanged?(false)
        try await checkToolbars(false)
        app.page.hoverChanged?(true)
        try await checkToolbars(true)
        print("PASS 贴边常驻时工具栏随指针进出，纸面保持不透明")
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
        try await checkParked(NSPoint(x:w.frame.maxX-4,y:w.frame.maxY-3), "左侧飞机的透明角落不触发")
        pointer = NSPoint(x:w.frame.midX+12,y:w.frame.midY+4)
        try await waitForCompact(false)
        try check(w.frame.width == full.width,"悬停在镜像后的左侧机翼也能直接展开")
        pointer.x = area.midX
        try await waitForCompact(true)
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
        let pinX=try await js("const r=$('#pin').getBoundingClientRect();return r.left+r.width/2") as! Double
        pointer=NSPoint(x:w.frame.minX+pinX,y:w.frame.maxY-29)
        dragEvent(.leftMouseDown)
        try check(!w.dragging,"左侧图钉不会触发窗口拖动")
        dragEvent(.leftMouseUp)
        try await wait()
        try check(w.level == .normal,"点击左侧图钉取消置顶")
        try await js("hit('#left #pin')")
        try await wait()
        try check(w.level == .floating,"点击左侧图钉开启置顶")
        w.pointerLocation = { NSEvent.mouseLocation }
        let rect=PaperWindow.bounded(NSRect(x:-501,y:-400,width:300,height:101),by:area,edge:.free)
        try check(area.contains(rect) && rect.width == 348 && rect.height == 330, "屏幕范围与最小尺寸")
        w.setFrame(rect,display:true)
        try await wait()
        try await headerLayout()
        print("PASS 默认与最小窗口下图钉在左、拖动条居中")
        try await scrollbars()
        try await js("""
        e.commands.setContent('- [ ] 周末计划和旅行前需要准备的物品\\n  - [x] 确认天气\\n  - [ ] 票务\\n- [ ] 行程安排',{contentType:'markdown'})
        $('#scroll').scrollTop=0
        """)
        try await snapshot("SmallTasks")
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
        try await lastNote()
        try FileManager.default.removeItem(at:app.library.root)
        print("ALL PASS")
        exit(0)
    }
}
