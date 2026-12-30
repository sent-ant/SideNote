import { Editor, Node, Extension, InputRule } from '@tiptap/core'
import { TextSelection } from '@tiptap/pm/state'
import { Paragraph } from '@tiptap/extension-paragraph'
import { StarterKit } from '@tiptap/starter-kit'
import { TextStyle, Color } from '@tiptap/extension-text-style'
import { Highlight } from '@tiptap/extension-highlight'
import { Image } from '@tiptap/extension-image'
import { TaskList } from '@tiptap/extension-task-list'
import { TaskItem } from '@tiptap/extension-task-item'
import { Placeholder } from '@tiptap/extension-placeholder'
import { Markdown } from '@tiptap/markdown'

export function formatSize(bytes) {
  return bytes < 1024 ? bytes + ' B' : bytes < 1048576 ? Math.ceil(bytes/1024) + ' KB' : (bytes / 1048576).toFixed(1) + ' MB'
}

const Attachment = Node.create({
  name: 'attachment', group: 'inline', inline: true, atom: true, draggable: true, selectable:true,
  addAttributes() {
    return { id: {default:''}, name: {default:''}, size: {default:0} }
  },
  parseHTML() {
    return [{tag:'span[data-asset]', getAttrs: e => ({
      id:e.dataset.asset, name:e.dataset.name, size:Number(e.dataset.size)
    })}]
  },
  renderHTML({node}) {
    const {id,name,size} = node.attrs
    return ['span', {class:'attachment','data-asset':id,'data-name':name,'data-size':size,
      contenteditable:'false',title:name+' · 单击查看，⌘ 点击打开'},
      ['svg',{xmlns:'http://www.w3.org/2000/svg',viewBox:'0 0 24 24',width:16,height:16,fill:'none',stroke:'currentColor','stroke-width':1.8},
        ['path',{d:'M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z M14 2V8H20 M8 13H16 M8 17H13'}]],
      ['b',{},String(name)],['small',{}, formatSize(size)]]
  },
  renderText: ({node}) => node.attrs.name,
  renderMarkdown: node => '[' + node.attrs.name.replace(/[\[\]]/g,'') + '](fuasset://local/' + node.attrs.id + ')'
})

const TaskShortcut = Extension.create({
  name: 'taskShortcut', priority:110,
  addKeyboardShortcuts() {
    return {
      Enter: () => {
        const {state,view}=this.editor
        const {$cursor}=state.selection
        if (!$cursor || $cursor.depth<2 || $cursor.parent.type.name!=='paragraph' ||
            $cursor.parentOffset!==$cursor.parent.content.size) return false
        const item=$cursor.node(-1)
        if (item.type.name!=='taskItem' || item.maybeChild($cursor.indexAfter(-1))?.type.name!=='taskList') return false
        // Splitting the paragraph here would reparent the entire sublist.
        const pos=$cursor.after(-1)
        const tr=state.tr.insert(pos,item.type.createAndFill())
        view.dispatch(tr.setSelection(TextSelection.create(tr.doc,pos+2)).scrollIntoView())
        return true
      }
    }
  },
  addInputRules() {
    // After an initial "- " has become a bullet, "[ ] " should convert it to a task.
    return [new InputRule({
      find: /^\[([xX ]?)\]\s$/,
      handler: ({state,range,match,chain}) => {
        const { $from } = state.selection
        if ($from.depth < 3 || $from.node(-1).type.name !== 'listItem' || $from.node(-2).type.name !== 'bulletList') return null
        const cmd = chain().deleteRange(range).liftListItem('listItem').toggleTaskList()
        if (/x/i.test(match[1])) cmd.updateAttributes('taskItem',{checked:true})
        cmd.run()
      }
    })]
  }
})

// Visit through non-task containers, but never count a task's children twice.
export function taskProgress(parent) {
  let done=0, total=0
  parent.descendants(node=>{
    if (node.type.name!=='taskItem') return !node.isTextblock
    total++
    if (node.attrs.checked) done++
    return false
  })
  return {done,total}
}

const LocalTaskItem = TaskItem.extend({
  addNodeView() {
    const create=this.parent()
    return props=>{
      const view=create(props)
      const {contentDOM,update}=view
      // Keep the progress label outside the editable document and Markdown.
      const renderProgress=node=>{
        const {done,total}=taskProgress(node)
        if (total) {
          contentDOM.dataset.subtasks=done+' / '+total
          contentDOM.style.setProperty('--completed',100*done/total+'%')
        } else {
          delete contentDOM.dataset.subtasks
          contentDOM.style.removeProperty('--completed')
        }
      }
      renderProgress(props.node)
      view.update=(node,...args)=>{
        if (!update(node,...args)) return false
        renderProgress(node)
        return true
      }
      return view
    }
  }
})

function taskLabel(node) {
  const {done,total}=taskProgress(node)
  return '待办 '+node.firstChild.textContent+(total?'，子任务已完成 '+done+' 项，共 '+total+' 项':'')
}

const LocalParagraph = Paragraph.extend({
  parseMarkdown(token,helpers) {
    if (token.tokens?.length === 1 && token.tokens[0].type === 'image') {
      return helpers.createNode('paragraph',{},helpers.parseInline(token.tokens))
    }
    return this.parent(token,helpers)
  }
})

const LocalImage = Image.extend({
  parseHTML() { return [{tag:'img[src^="fuasset://local/"]'}] },
  parseMarkdown(token, helpers) {
    // Pasted Markdown may refer to remote or relative paths. Preserve their
    // source text without requesting untrusted resources in the background.
    return helpers.createTextNode('!['+(token.text||'')+']('+token.href+')')
  },
  addInputRules() { return [] }
})

const RichStyle = TextStyle.extend({
  renderMarkdown(node,h) {
    const color = node.attrs?.color
    const text = h.renderChildren(node)
    return /^#[\da-f]{3,8}$/i.test(color) ? '<span style="color:' + color + '">' + text + '</span>' : text
  }
})

export function createEditor({element,content,onUpdate,onSelectionUpdate,onFile,onLink,onAsset}) {
  return new Editor({
    element, content,
    extensions: [
      StarterKit.configure({
        paragraph:false, heading:{levels:[1,2,3]}, link:{openOnClick:false, defaultProtocol:'https',enableClickSelection:false},
        dropcursor:{color:'#b08a40'}
      }), LocalParagraph, TaskShortcut, TaskList, LocalTaskItem.configure({nested:true, a11y:{checkboxLabel:taskLabel}}),
      RichStyle, Color, Highlight.configure({multicolor:true}), LocalImage, Attachment,
      Placeholder.configure({placeholder:'写点什么…', showOnlyCurrent:false}), Markdown
    ],
    editorProps: {
      attributes:{spellcheck:'false','aria-label':'便签正文'},
      handleDOMEvents: {
        beforeinput(view,event) {
          // After IME confirmation WebKit may deliver a native paragraph break
          // while ProseMirror still ignores Enter keydowns. Reuse its keymap
          // only for an actual break, never for composition or Shift+Enter.
          if (event.inputType!=='insertParagraph' || event.isComposing || view.composing ||
              !event.cancelable || event.defaultPrevented) return false
          const {$from,$to}=view.state.selection
          if ($from.depth<2 || $from.node(-1).type.name!=='taskItem' || !$from.sameParent($to)) return false
          const enter=new KeyboardEvent('keydown',{key:'Enter',code:'Enter'})
          if (!view.someProp('handleKeyDown',handler=>handler(view,enter))) return false
          event.preventDefault()
          return true
        }
      },
      handleClick(view,pos,event) {
        const link = event.target.closest('a')
        if (link) { onLink(link.getAttribute('href'),pos,event.metaKey); return true }
        return false
      },
      handleClickOn(view,pos,node,nodePos,event,direct) {
        if (direct && (node.type.name === 'attachment' || node.type.name === 'image')) {
          onAsset(node,nodePos,event.metaKey); return true
        }
        return false
      },
      handlePaste(view,event) {
        const files = Array.from(event.clipboardData?.files || [])
        if (files.length) { files.forEach(onFile); return true }
        return false
      },
      handleDrop(view,event) {
        const files = Array.from(event.dataTransfer?.files || [])
        if (files.length) { files.forEach(onFile); return true }
        return false
      }
    },
    onUpdate,onSelectionUpdate,
    onTransaction({transaction,editor}) {
      if (transaction.storedMarksSet) onSelectionUpdate({editor})
    }
  })
}

export function starter() {
  return '<ul data-type="taskList">' +
    '<li data-type="taskItem" data-checked="true"><p>开启第一张便签</p></li>' +
    '<li data-type="taskItem"><p>点一下方框，<strong>完成待办</strong></p></li>' +
    '<li data-type="taskItem"><p>选中一段文字，<span style="color:#cc6145">换个颜色</span></p></li>' +
    '</ul><hr><h3>随手记</h3>' +
    '<p>拖动顶部靠近屏幕边缘，便签就会吸附。试试把图片和文件直接拖进来。</p>' +
    '<p>按 <code>⌘ N</code> 新建一张空白便签。</p>'
}
