import {
  StickyNote,Plus,ChevronDown,Pin,Palette,PanelRight,Ellipsis,X,
  SquareCheckBig,Bold,Italic,Strikethrough,Image,Link2,Paperclip,
  CalendarDays,ChevronLeft,ChevronRight,Trash2,ArchiveRestore,Files,Download,
  List,ListOrdered,Code,SquareCode,Heading1,Heading2,Heading3,Quote,Minus,RemoveFormatting,Underline,
  Check,PanelLeft,AppWindow,ExternalLink,Unlink,FolderOpen,FileText,RotateCcw,Info,Type,Undo2,Redo2
} from 'lucide'
const glyphs = {
  notes:StickyNote,new:Plus,down:ChevronDown,pin:Pin,theme:Palette,dock:PanelRight,more:Ellipsis,hide:X,
  taskList:SquareCheckBig,bold:Bold,italic:Italic,strike:Strikethrough,image:Image,link:Link2,file:Paperclip,
  calendar:CalendarDays,back:ChevronLeft,next:ChevronRight,trash:Trash2,restore:ArchiveRestore,copy:Files,export:Download,
  bulletList:List,orderedList:ListOrdered,code:Code,codeBlock:SquareCode,h1:Heading1,h2:Heading2,h3:Heading3,blockquote:Quote,
  hr:Minus,clear:RemoveFormatting,underline:Underline,check:Check,left:PanelLeft,right:PanelRight,free:AppWindow,
  open:ExternalLink,unlink:Unlink,folder:FolderOpen,doc:FileText,reset:RotateCcw,info:Info,text:Type,undo:Undo2,redo:Redo2
}
export function icon(id,size=18) {
  const attrs = o => Object.entries(o).map(([k,v])=> k+'="'+v+'"').join(' ')
  return '<svg aria-hidden="true" width="'+size+'" height="'+size+'" viewBox="0 0 24 24" stroke="currentColor" fill="none" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">'+
    glyphs[id].map(([tag,a])=>'<'+tag+' '+attrs(a)+'/>').join('')+'</svg>'
}

export const themes = {
  wheat:['奶油黄','255 249 222','#40392c','#857a60','#c88b18','#ffda6b','#fffdf4','#3272a7'],
  white:['云朵白','252 251 248','#383736','#84817c','#96734b','#eed19a','#fffefa','#3974b6'],
  peach:['桃花粉','255 236 234','#503737','#976d68','#c35757','#ffb7ae','#fff9f9','#99528a'],
  grass:['嫩芽绿','230 246 228','#2b4539','#607f68','#43835a','#a6d9a0','#f9fff7','#33719d'],
  sky:['晴空蓝','228 242 255','#294155','#687d94','#437fc0','#a4cef9','#f8fbff','#235da2'],
  lilac:['紫藤','242 236 255','#493856','#827189','#9165bf','#cfb8fc','#fcfaff','#8652af'],
  ink:['墨夜','41 42 47','#ecebe7','#b4b2ae','#f4c566','#735821','#34353b','#9ac4f0']
}
export const $ = s => document.querySelector(s)
export const all = s => Array.from(document.querySelectorAll(s))
export const post = (type,data={}) => window.webkit.messageHandlers.note.postMessage({type,...data})
export const esc = text => String(text).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
export const button = (id,label,child=icon(id),cls='') => '<button type="button" class="'+cls+'" data-cmd="'+id+'" title="'+label+'" aria-label="'+label+'">'+child+'</button>'
export const row = (id,label,img=id,end='',cls='') => button(id,label,(img?icon(img,16):'')+'<span class="grow">'+label+'</span>'+end,'row '+cls)
export const toggle = (id,name,on,img) => row(id,name,img,'<i role="switch" aria-checked="'+on+'" class="switch '+(on?'active':'')+'"></i>')
export const action = (id,label,primary=false) => button(id,label,label,'action'+(primary?' primary':''))
export const hot = keys => '<kbd>'+keys+'</kbd>'
export const uid = () => crypto.randomUUID()
export function setup() {
  const tool = (id,name,child) => button(id,name,child,'ico').replace('<button ','<button id="'+id+'" ')
  $('#left').innerHTML = tool('notes','所有便签  ⌘F',icon('notes',18)+'便签'+icon('down',13)) +
    tool('new','新建便签  ⌘N',icon('new',19)) + tool('pin','始终置顶  ⇧⌘P')
  $('#right').innerHTML = tool('dock','侧边吸附') + tool('theme','主题与透明度  ⌘,') +
    tool('more','更多操作',icon('more',20)) + tool('hide','收起窗口  ⌘W',icon('hide',17))
  $('#calendar').innerHTML = icon('calendar',13)
  const sep = '<div class="sep"></div>'
  $('#tools').innerHTML =
    tool('taskList','待办事项  ⇧⌘9',icon('taskList',19)) + tool('style','标题与段落样式','Aa') + sep +
    tool('bold','粗体  ⌘B') + tool('italic','斜体  ⌘I') + tool('strike','删除线  ⇧⌘X') + tool('color','文字颜色与高亮','A') + sep +
    tool('image','插入图片') + tool('link','插入链接  ⌘K') + tool('file','插入文件')
}
