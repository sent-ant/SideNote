import * as flight from './flight.js'
import {createEditor,starter,taskProgress} from './editor.js'
import {$,all,post,icon,themes,setup,row,toggle,action,hot,uid,esc} from './ui.js'

const root = document.documentElement
const title = $('#title'), scroll = $('#scroll'), menu = $('#menu'), layer = $('#layer')
let editor, state, note, win, pop='', toastTimer, currentAsset, currentLink
const colors = ['#cc6145','#bf791c','#3e935d','#138d91','#3576c5','#895abd','#ce5481']
const highlights = ['#ffd1c6','#ffe694','#d0ed9b','#a9ebdc','#c2defd','#e1ceff','#ffc7e6']
const defaults = {opacity:92,hoverOpacity:100,size:16,grid:false,plane:true}

window.addEventListener('error', e => {
  if (e.message) post('error',{text:e.message+' '+e.filename+':'+e.lineno})
})
window.addEventListener('unhandledrejection', e => post('error',{text:String(e.reason)}))

function toast(text) {
  const target = $('#toast')
  target.textContent = text
  target.classList.add('show')
  clearTimeout(toastTimer)
  toastTimer = setTimeout(()=>target.classList.remove('show'),2300)
}
function save() { post('save',{state}) }
function touch() { note.updated=Date.now(); save() }
function blank(theme='wheat') {
  return {id:uid(), title:'', created:Date.now(), updated:Date.now(),theme,doc:{type:'doc',content:[{type:'paragraph'}]}}
}
function init(data) {
  setup()
  const fresh = !data.state
  win = data
  const first = blank()
  first.title = '你好，浮笺'
  state = data.state ?? {current:first.id,notes:[first],prefs:{...defaults}}
  state.prefs = {...defaults,...state.prefs}
  delete win.state
  load(state.current,fresh ? starter() : null)
  applyWindow(data)
  if (fresh) save()
  if (data.testing) window.testing = {get editor(){return editor}, get state(){return state}, get note(){return note}, run,load,applyWindow,flight}
  post('started',{plane:flight.parkedPlane})
}
function fitTitle() {
  if (root.classList.contains('compact')) return
  title.style.height='auto'
  title.style.height = Math.ceil(title.scrollHeight)+'px'
}
function applyTheme() {
  const palette = themes[note.theme] ?? themes.wheat
  ;['paper','ink','muted','accent','tint','pop','link'].forEach((key,i)=>root.style.setProperty('--'+key,palette[i+1]))
  const p = state.prefs
  root.style.setProperty('--opacity',p.opacity/100)
  root.style.setProperty('--hoverOpacity',p.hoverOpacity/100)
  root.style.setProperty('--size',p.size+'px')
  $('#paper').classList.toggle('grid',p.grid)
  $('.plane').toggleAttribute('hidden',!p.plane)
  root.style.colorScheme = note.theme==='ink'?'dark':'light'
  fitTitle()
}
function setHover(inside) {
  win.hover=inside
  // Close transient menus together with their toolbar buttons.
  // Preserve live searches, link drafts and sliders when the pointer leaves.
  if (!inside && pop && !menu.querySelector('input')) dismiss()
  root.classList.toggle('inside',inside)
}
function applyWindow(data) {
  Object.assign(win,data)
  root.dataset.edge = win.edge
  setHover(win.hover)
  if (!win.moving) flight.settle(win.compact)
  active('pin',win.pinned)
  active('dock',win.edge!=='free')
  $('#dock').innerHTML = icon(win.edge==='left'?'left':'right')
  $('#dock').title = win.edge==='free' ? '侧边吸附' :
    (win.edge==='left'?'已吸附到左侧':'已吸附到右侧')+(win.autoHide?' · 移出自动收起':' · 保持展开')
  $('#pin').title = (win.pinned?'取消置顶':'始终置顶') + '  ⇧⌘P'
  if (pop==='dock') showDock()
  if (!win.compact) fitTitle()
}
function load(id,initial=null) {
  $('#toast').classList.remove('show')
  const next = state.notes.find(n=>n.id===id && !n.removed)
  if (!next) return
  editor?.destroy()
  note = next
  state.current = id
  title.value = note.title
  const date = new Date(note.created)
  $('#date').textContent = (date.getMonth()+1)+'月'+date.getDate()+'日　星期'+'日一二三四五六'[date.getDay()]
  applyTheme()
  editor = createEditor({
    element:$('#editor'), content:initial || note.doc,
    onUpdate({editor:ed}) { note.doc=ed.getJSON(); updateProgress(); reflect(ed); touch() },
    onSelectionUpdate({editor:ed}) { reflect(ed) },
    onLink: (href,pos,direct) => {
      if (direct) { post('openURL',{href}); return }
      editor.chain().setTextSelection(pos).extendMarkRange('link').run()
      showLink(href)
    },
    onAsset: (node,pos,direct) => {
      editor.commands.setNodeSelection(pos)
      const id = node.type.name==='image' ? node.attrs.src.split('/').pop() : node.attrs.id
      if (direct) { post('openAsset',{id}); return }
      currentAsset=id
      openMenu('asset','<h4 class="ellipsis">'+esc(node.attrs.name || node.attrs.alt || '图片')+'</h4>'+
        row('openAsset','打开原件','open')+row('reveal','在访达中显示','folder')+
        '<hr>'+row('removeAsset','从便签移除','trash','','danger'),'wide center')
    },
    onFile(file) {
      const reader = new FileReader()
      reader.onload = ()=>post('pasteFile',{base64:reader.result.split(',')[1],name:file.name || '图片.png'})
      reader.onerror = ()=>toast('读取失败，请尝试使用附件按钮')
      reader.readAsDataURL(file)
    }
  })
  if (initial) note.doc=editor.getJSON()
  updateProgress()
  reflect(editor)
  scroll.scrollTop=0
}
function updateProgress() {
  const {done,total}=taskProgress(editor.state.doc)
  const progress=$('#progress')
  const nested=editor.view.dom.querySelector('[data-subtasks]')
  const label=nested?'主任务':'待办'
  progress.innerHTML=total ? '<i style="--portion:'+(100*done/total)+'%"></i>'+
    (nested?'主任务 ':'')+done+' / '+total : ''
  progress.title=total ? label+'已完成 '+done+' 项，共 '+total+' 项' : ''
}
function active(id,on) {
  const b=$('#'+id)
  b.classList.toggle('on',on)
  b.setAttribute('aria-pressed',on?'true':'false')
}
function reflect(ed) {
  for (const name of ['bold','italic','strike','taskList','link']) active(name,ed.isActive(name))
  active('style',['heading','bulletList','orderedList','blockquote','codeBlock','code','underline'].some(n=>ed.isActive(n)))
  $('#color').style.setProperty('--chosen',ed.getAttributes('textStyle').color || ed.getAttributes('highlight').color || colors[0])
}
function create(copy=false) {
  const entry = blank(note.theme)
  if (copy) { entry.title=(note.title || '无标题')+' 副本'; entry.doc=structuredClone(note.doc) }
  state.notes.unshift(entry)
  load(entry.id)
  save()
  title.focus()
  if (copy) title.select()
}
function remove(target=note) {
  target.removed=Date.now()
  if (target===note) {
    let next=sorted(false)[0]
    if (!next) {
      next=blank(note.theme)
      state.notes.unshift(next)
    }
    load(next.id)
    if (!pop && !next.title) title.focus()
  }
  save()
  toast('已移到废纸篓，可从便签列表恢复')
}
function sorted(trash) {
  return state.notes.filter(n=>Boolean(n.removed)===trash)
    .sort((a,b)=>(b.removed||b.updated)-(a.removed||a.updated))
}
function textOf(n) {
  return n.text || n.attrs?.name || n.attrs?.alt || (n.content||[]).map(textOf).join(n.type==='paragraph'?'':' ')
}
function openMenu(id,html,position='') {
  pop=id
  layer.hidden=false
  menu.className=position
  menu.innerHTML=html
  menu.scrollTop=0
  post('popup',{id})
}
function dismiss() {
  if (!pop) return
  pop=''
  layer.hidden=true
  menu.innerHTML=''
  post('popup')
}
function showNotes(trash=false) {
  openMenu('notes','<div class="flex"><h4></h4>'+
    action(trash?'list':'new',trash?'返回':'＋ 新建')+'</div>'+
    '<input type="search" id="query" aria-label="搜索" placeholder="搜索标题和正文"><div id="results"></div>'+
    (trash?'':'<hr>'+row('bin','废纸篓','trash',hot(''))), 'start wide')
  const search=$('#query'), results=$('#results')
  function filter() {
    const query=search.value.toLowerCase().trim()
    const entries=sorted(trash)
    $('#menu h4').textContent=(trash?'废纸篓':'所有便签')+'　'+entries.length
    if (!trash) $('#menu [data-cmd=bin] kbd').textContent=state.notes.length-entries.length
    const list = entries.map(n=>[n,textOf(n.doc)])
      .filter(([n,text])=>(n.title+' '+text).toLowerCase().includes(query))
    results.innerHTML = list.map(([n,text])=>{
      const name=esc(n.title||'无标题'), id=esc(n.id)
      const removeButton=trash?'':'<button type="button" class="quick-trash" data-remove="'+id+
        '" title="移到废纸篓" aria-label="将「'+name+'」移到废纸篓">'+icon('trash',15)+'</button>'
      return '<div class="note-row'+(n===note?' on':'')+'">'+
        '<button type="button" data-cmd="'+(trash?'restore:':'load:')+id+'" class="item">'+
        '<b>'+(trash?'恢复 · ':'')+name+'</b><small>'+esc(text.trim().slice(0,90)||'空白便签')+'</small></button>'+
        removeButton+'</div>'
    }).join('') ||
      '<p class="muted" style="text-align:center">'+(query?'没有找到便签':'废纸篓是空的')+'</p>'
  }
  results.onclick=e=>{
    const button=e.target.closest('[data-remove]')
    if (!button || trash) return
    const target=state.notes.find(n=>n.id===button.dataset.remove && !n.removed)
    if (!target) return
    const top=results.scrollTop
    remove(target)
    filter()
    results.scrollTop=top
    search.focus({preventScroll:true})
  }
  filter()
  search.oninput=filter
  search.onkeydown=e=>{if(e.key==='Enter'&&!e.isComposing) $('#results .item')?.click()}
  search.focus()
}
function showDock() {
  openMenu('dock',[['free','自由悬浮'],['left','吸附到左侧'],['right','吸附到右侧']].map(([id,label])=>
    row('dock:'+id,label,id,win.edge===id?icon('check',15):'')).join('')+
    '<hr>'+toggle('autoHide','贴边后自动收起',win.autoHide,null)+
    toggle('fold','纸飞机动画',win.fold,null)+toggle('pin','始终置顶',win.pinned,null))
}
function showMore() {
  openMenu('more',row('new','新建便签','new',hot('⌘N'))+row('copy','创建副本')+
    row('pasteMarkdown','粘贴 Markdown','doc')+row('export','导出 Markdown…','export',hot('⇧⌘S'))+'<hr>'+
    row('undo','撤销','undo',hot('⌘Z'))+row('redo','重做','redo',hot('⇧⌘Z'))+
    row('info','快捷输入指南')+'<hr>'+row('trash','移到废纸篓','trash','','danger'))
}
function guide() {
  openMenu('info','<div class="flex"><h4>快捷输入</h4>'+action('dismiss','完成')+'</div>'+
    [['加粗','**文字**'],['斜体','*文字*'],['删除线','~~文字~~'],['高亮','==文字=='],
      ['待办事项','[] 空格'],['标题','# 空格'],['项目列表','- 空格'],['引用','> 空格'],
      ['插入链接','⌘ K'],['打开链接或附件','⌘ 点击'],['暂时关闭吸附','⌥ 拖动']].map(([a,b])=>
      '<div class="flex label"><span>'+a+'</span>'+hot(b)+'</div>').join(''),'wide center')
}
function swatch(id,color,label,on) {
  return '<button data-cmd="'+id+'" class="swatch '+(on?'active':'')+'" title="'+label+'" aria-label="'+label+'" style="background:'+color+'">'+(on?icon('check',13):'')+'</button>'
}
function showTheme() {
  const p=state.prefs
  const range=(id,name,low,high,unit)=>'<label class="range"><span>'+name+'</span><input type="range" min="'+low+'" max="'+high+'" value="'+p[id]+'" data-range="'+id+'"><output>'+p[id]+unit+'</output></label>'
  openMenu('theme','<div class="flex"><h4>便签主题</h4>'+action('reset','恢复默认')+'</div>'+
    '<div class="swatches" style="margin:6px 3px 18px">'+Object.entries(themes).map(([key,t])=>swatch('theme:'+key,'rgb('+t[1]+')',t[0],key===note.theme)).join('')+'</div><hr>'+
    '<div class="flex label"><b>自由悬浮时的不透明度</b>'+action('transparent','静置透明')+'</div>'+
    range('opacity','静置时',0,100,'%')+range('hoverOpacity','鼠标移入时',0,100,'%')+
    '<hr style="margin-top:16px">'+range('size','正文字号',12,24,' px')+
    '<div style="height:7px"></div>'+toggle('grid','点阵背景',p.grid,null)+toggle('plane','纸飞机插画',p.plane,null),'wide')
  for (const input of all('[data-range]')) input.oninput = ()=>{
    const key=input.dataset.range
    p[key]=+input.value
    if (key==='opacity') p.hoverOpacity=Math.max(p.opacity,p.hoverOpacity)
    if (key==='hoverOpacity') p.opacity=Math.min(p.opacity,p.hoverOpacity)
    for (const r of all('[data-range]')) {
      const name=r.dataset.range
      r.value=p[name]
      r.nextElementSibling.textContent=p[name]+(name==='size'?' px':'%')
    }
    applyTheme()
    save()
  }
}
function showColors() {
  const names=['珊瑚红','琥珀黄','草绿','松石青','天蓝','紫罗兰','玫瑰粉']
  const palette=(id,label,values,current)=>'<div class="flex"><h4>'+label+'</h4>'+action(id+':none','清除')+'</div><div class="swatches" style="margin:4px 3px">'+values.map((c,i)=>
    swatch(id+':'+c,c,names[i],current===c)).join('')+'</div>'
  openMenu('color',palette('fg','文字颜色',colors,editor.getAttributes('textStyle').color)+
    '<hr style="margin:16px 0 9px">'+palette('bg','高亮颜色',highlights,editor.getAttributes('highlight').color),'wide bottom')
}
function showStyle() {
  const styles=[['text','正文'],['h1','大标题'],['h2','中标题'],['h3','小标题'],['bulletList','项目列表'],['orderedList','编号列表'],
    ['blockquote','引用'],['underline','下划线'],['code','行内代码'],['codeBlock','代码块'],['hr','分割线'],['clear','清除格式']]
  openMenu('style','<div class="pair">'+styles.map(([id,label])=>row(id,label)).join('')+'</div>','bottom start')
}
function showLink(fromClick) {
  const {from,to}=editor.state.selection
  currentLink=fromClick || editor.getAttributes('link').href || ''
  const text=editor.state.doc.textBetween(from,to,' ')
  openMenu('link','<h4>'+(currentLink?'编辑链接':'插入链接')+'</h4>'+
    '<form id="linkForm"><input id="label" aria-label="链接文字" placeholder="显示文字（可选）" value="'+esc(text)+'">'+
    '<input id="href" aria-label="网址" type="text" placeholder="https://…" value="'+esc(currentLink || (/^https?:\/\//i.test(text)?text:''))+'" required style="margin:9px 0 12px">'+
    '<div class="flex">'+(currentLink?action('open','打开')+action('unlink','移除'):'')+'<i class="grow"></i>'+action('dismiss','取消')+'<button class="primary action">确定</button></div></form>','wide center')
  $('#href').focus()
  $('#linkForm').onsubmit=e=>{
    e.preventDefault()
    let href=$('#href').value.trim()
    if (!/^[a-z][a-z\d+.-]*:/i.test(href)) href='https://'+href
    try {
      const url=new URL(href)
      if (!['http:','https:','mailto:'].includes(url.protocol)) throw Error()
      href=url.href
    } catch { toast('请输入有效的网址或 mailto 链接'); return }
    const label=$('#label').value.trim()
    dismiss()
    let chain=editor.chain().focus()
    if (currentLink) chain=chain.extendMarkRange('link')
    if (!editor.state.selection.empty && label===text) chain.setLink({href}).run()
    else chain.insertContent({type:'text',text:label||href, marks:[{type:'link',attrs:{href}}]}).unsetLink().run()
  }
}
function insert(data) {
  dismiss()
  const pos = data.x===undefined ? undefined : editor.view.posAtCoords({left:data.x,top:data.y})?.pos
  const chain=editor.chain().focus()
  if (pos!=null) chain.setTextSelection(pos)
  const content=data.assets.map(a=> a.image
    ? {type:'image',attrs:{src:'fuasset://local/'+a.id,alt:a.name,title:a.name+' · 单击查看，⌘ 点击打开'}}
    : {type:'attachment',attrs:{id:a.id,name:a.name,size:a.size}})
  chain.insertContent(content).scrollIntoView().run()
}
function edit(id,arg) {
  let c=editor.chain().focus()
  const commands={
    bold:()=>c.toggleBold(),italic:()=>c.toggleItalic(),strike:()=>c.toggleStrike(),underline:()=>c.toggleUnderline(),
    taskList:()=>c.toggleTaskList(),bulletList:()=>c.toggleBulletList(),orderedList:()=>c.toggleOrderedList(),
    h1:()=>c.toggleHeading({level:1}),h2:()=>c.toggleHeading({level:2}),h3:()=>c.toggleHeading({level:3}),
    text:()=>c.setParagraph(),blockquote:()=>c.toggleBlockquote(),hr:()=>c.setHorizontalRule(),
    code:()=>c.toggleCode(),codeBlock:()=>c.toggleCodeBlock(),clear:()=>c.unsetAllMarks().clearNodes(),
    fg:()=>arg==='none'?c.unsetColor():c.setColor(arg),
    bg:()=>arg==='none'?c.unsetHighlight():c.setHighlight({color:arg}),
    unlink:()=>c.extendMarkRange('link').unsetLink(),removeAsset:()=>c.deleteSelection(),
    undo:()=>c.undo(),redo:()=>c.redo()
  }
  commands[id]?.().run()
  reflect(editor)
}
function run(cmd) {
  const [id,arg]=cmd.split(':')
  if (id===pop && !arg) { dismiss(); return }
  switch(id) {
    case 'notes': case 'list':return showNotes()
    case 'bin':return showNotes(true)
    case 'dock':if (!arg) return showDock(); break
    case 'theme':if (!arg) return showTheme(); break
    case 'color':return showColors()
    case 'link':return showLink()
    case 'style':return showStyle()
    case 'more':return showMore()
    case 'info':return guide()
    case 'autoHide':
      if (win.edge!=='free') dismiss()
      return post(id)
    case 'fold':case 'pin':return post(id)
  }
  dismiss()
  switch(id) {
    case 'dismiss':break
    case 'load':load(arg); save(); break
    case 'restore':delete state.notes.find(n=>n.id===arg).removed; load(arg); touch(); break
    case 'new':create(); break
    case 'copy':create(true); break
    case 'trash':remove(); break
    case 'hide':post('hide');break
    case 'dock':post('dock',{edge:arg});break
    case 'theme':case 'reset':case 'grid':case 'plane':case 'transparent':
      if (id==='theme') note.theme=arg
      if (id==='reset') {note.theme='wheat';state.prefs={...defaults}}
      if (id==='grid'||id==='plane') state.prefs[id]=!state.prefs[id]
      if (id==='transparent') {state.prefs.opacity=0;state.prefs.hoverOpacity=100}
      applyTheme();save();showTheme();break
    case 'pasteMarkdown':post('pasteMarkdown');break
    case 'image':post('pickImage');break
    case 'file':post('pickFile');break
    case 'openAsset':case 'reveal':post(id,{id:currentAsset});break
    case 'open':post('openURL',{href:currentLink});break
    case 'export':post('export',{text:(note.title?'# '+note.title+'\n\n':'')+editor.getMarkdown(),name:note.title||'浮笺'});break
    default:edit(id,arg)
  }
}

document.addEventListener('mousedown',e=>{
  if(e.target.closest('button')) e.preventDefault()
  if(e.target===layer) {e.preventDefault(); dismiss()}
})
document.addEventListener('click',e=>{
  const b=e.target.closest('[data-cmd]')
  if (b) run(b.dataset.cmd)
})
document.addEventListener('keydown',e=>{
  if (e.isComposing) return
  if (e.key==='Escape' && pop) {e.preventDefault();dismiss();editor.commands.focus()}
})
title.oninput = ()=>{note.title=title.value;fitTitle();touch()}
title.onkeydown = e=>{
  if(e.isComposing) return
  if (e.key==='Enter' || (e.key==='ArrowDown' && title.selectionEnd===title.value.length)) {
    e.preventDefault();editor.commands.focus('start')
  }
}
$('#saveError').onclick=save
window.addEventListener('resize',()=>{if (note) fitTitle()})
window.fromMac = (type,data) => {
  switch (type) {
    case 'init':init(data);break
    case 'command':
      if (['undo','redo'].includes(data.id) && document.activeElement.matches('textarea,input')) document.execCommand(data.id)
      else run(data.id)
      break
    case 'markdown':
      try {
        if (!editor.chain().focus().insertContent(data.text,{contentType:'markdown'}).run()) toast('无法识别格式，请用 ⌘ V 粘贴原文')
      } catch { toast('无法识别格式，请用 ⌘ V 粘贴原文') }
      break
    case 'flush':return state
    case 'hover':setHover(data.inside);break
    case 'window':applyWindow(data);break
    case 'motion':
      if (data.hide) dismiss()
      flight.move(data)
      break
    case 'dismiss':dismiss();break
    case 'insert':insert(data);break
    case 'toast':toast(data.text);break
    case 'saved':$('#saveError').hidden=true;break
    case 'saveError':$('#saveError').hidden=false;$('#saveError').textContent='保存失败，点击重试 · '+data.message;break
  }
}
post('ready')
