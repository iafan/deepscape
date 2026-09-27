import { useEffect, useRef, useCallback } from 'react'
import { useEditor, EditorContent } from '@tiptap/react'
import StarterKit from '@tiptap/starter-kit'
import { Markdown } from '@tiptap/markdown'
import Typography from '@tiptap/extension-typography'
import { TaskList, TaskItem } from '@tiptap/extension-list'
import { ManipulateListItems } from './ManipulateListItems'
import { MergeAdjacentLists } from './MergeAdjacentLists'
import { OrderedListStart } from './OrderedListStart'

function App() {
  const lastSavedRef = useRef<string>('')
  const timerRef = useRef<ReturnType<typeof setInterval> | null>(null)

  const save = useCallback((editor: ReturnType<typeof useEditor>) => {
    if (!editor) return
    const md = editor.getMarkdown()
    if (md === lastSavedRef.current) return
    lastSavedRef.current = md
    return fetch('save', {
      method: 'POST',
      headers: { 'Content-Type': 'text/plain' },
      body: md,
    })
  }, [])

  const editor = useEditor({
    extensions: [StarterKit.configure({ orderedList: false }), OrderedListStart, TaskList, TaskItem.configure({ nested: true }), ManipulateListItems, MergeAdjacentLists, Typography, Markdown],
    content: '',
    editorProps: {
      scrollMargin: { top: 80, bottom: 80, left: 0, right: 0 },
      scrollThreshold: { top: 80, bottom: 80, left: 0, right: 0 },
    },
    onBlur({ editor }) {
      save(editor)
    },
    onUpdate({ editor }) {
      // Reset the auto-save timer on each edit
      if (timerRef.current) clearInterval(timerRef.current)
      timerRef.current = setInterval(() => save(editor), 60000)
    },
  })

  useEffect(() => {
    if (!editor) return

    fetch('load')
      .then((res) => res.text())
      .then((text) => {
        lastSavedRef.current = text
        editor.commands.setContent(text, { contentType: 'markdown' })
        editor.commands.focus('start')
      })
  }, [editor])

  // The tab's args changed (see argsMessage in main.go): save unsaved edits to the
  // file being left, then reload on the new args.
  useEffect(() => {
    if (!editor) return
    const onMessage = async (e: MessageEvent) => {
      if (e.data?.type !== 'args') return
      await save(editor)
      location.replace('?' + e.data.query)
    }
    window.addEventListener('message', onMessage)
    return () => window.removeEventListener('message', onMessage)
  }, [editor, save])

  // Set up initial auto-save timer
  useEffect(() => {
    if (!editor) return
    timerRef.current = setInterval(() => save(editor), 60000)
    return () => {
      if (timerRef.current) clearInterval(timerRef.current)
    }
  }, [editor, save])

  return <EditorContent editor={editor} />
}

export default App
