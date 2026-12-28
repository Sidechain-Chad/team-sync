import { Controller } from "@hotwired/stimulus"
import { Editor } from '@tiptap/core'
import StarterKit from '@tiptap/starter-kit'
import Link from '@tiptap/extension-link'
import Image from '@tiptap/extension-image'
import Placeholder from '@tiptap/extension-placeholder'

export default class extends Controller {
  static targets = [
    "element", "input", "fileInput", "cancel",
    "toolbar", "headingMenu", "moreMenu", "linkMenu", "imageMenu", "insertMenu"
  ]

  // Optional. When set (the card description form sets it per card), Escape
  // keeps an unsaved draft in localStorage under this key and reopening the
  // editor restores it — Trello's "Unsaved changes" behaviour. The badge on
  // the read-only description is description_draft_controller.js.
  static values = { draftKey: String }

  connect() {
    this.editor = new Editor({
      element: this.elementTarget,
      extensions: [
        StarterKit.configure({ link: false }),
        Link.configure({ openOnClick: false }),
        Image,
        Placeholder.configure({ placeholder: 'Add a more detailed description...' }),
      ],
      content: this.inputTarget.value,
      // Trello puts the cursor in the editor as soon as it opens; without
      // this the first keystrokes went to the page (and its shortcuts).
      autofocus: 'end',
      onUpdate: ({ editor }) => {
        this.draftEnded = false
        this.inputTarget.value = editor.getHTML()
      },
    })

    // What "unchanged" means for the draft check below: the saved
    // description as tiptap normalises it, captured before any draft is
    // restored on top.
    this.savedHTML = this.editor.getHTML()
    this.restoreDraft()

    this.boundEscape = this.handleEscape.bind(this)
    this.element.addEventListener('keydown', this.boundEscape)

    // Belt-and-braces: when the form submits, copy the editor's current
    // HTML into the hidden input. onUpdate normally handles this on every
    // keystroke, but this guarantees we never submit a stale value.
    this.formEl = this.element.closest('form')
    if (this.formEl) {
      this.boundFormSubmit = this.syncOnSubmit.bind(this)
      this.formEl.addEventListener('submit', this.boundFormSubmit)
    }

    // Close any open toolbar submenu when clicking elsewhere on the page.
    this.boundCloseMenus = this.closeAllMenus.bind(this)
    document.addEventListener('mousedown', this.boundCloseMenus)

    // Cmd+K / Ctrl+K opens the link menu (with selected text pre-filled).
    this.boundLinkShortcut = this.handleLinkShortcut.bind(this)
    this.element.addEventListener('keydown', this.boundLinkShortcut)
  }

  disconnect() {
    // The editor can go away without being left: attaching a file or marking
    // the card complete re-renders the whole card, and closing the card drops
    // it. Unsaved text is kept as a draft then too, unless Save or Cancel
    // just ended it.
    if (this.editor && !this.draftEnded) this.saveDraft()

    if (this.formEl && this.boundFormSubmit) {
      this.formEl.removeEventListener('submit', this.boundFormSubmit)
    }
    document.removeEventListener('mousedown', this.boundCloseMenus)
    this.element.removeEventListener('keydown', this.boundLinkShortcut)
    this.element.removeEventListener('keydown', this.boundEscape)
    if (this.editor) this.editor.destroy()
  }

  // -- Escape / drafts (Trello) --
  //
  // Escape peels one layer: an open toolbar submenu closes first; otherwise
  // the editor closes, keeping any unsaved text as a draft. Stopped here so
  // the board's document-level Escape doesn't also close the card modal.
  handleEscape(event) {
    if (event.key !== 'Escape' || !this.hasCancelTarget) return

    event.preventDefault()
    event.stopPropagation()

    if (this.anyMenuOpen()) {
      this.closeAllMenus()
      this.editor.commands.focus()
      return
    }

    this.stashAndClose()
  }

  // Leave the editor, keeping unsaved text as a draft. Escape lands here, and
  // so does dropdown_controller opening another popover (the tiptap:stash
  // event, bound in the description form).
  stashAndClose() {
    if (!this.hasCancelTarget) return

    this.saveDraft()

    // Same destination as the Cancel link, but without its click handler,
    // which discards the draft.
    const frame = this.element.closest('turbo-frame')
    if (frame) frame.src = this.cancelTarget.href
  }

  anyMenuOpen() {
    return ['headingMenu', 'moreMenu', 'linkMenu', 'imageMenu', 'insertMenu'].some((name) => {
      const has = this[`has${name.charAt(0).toUpperCase()}${name.slice(1)}Target`]
      return has && !this[`${name}Target`].classList.contains('hidden')
    })
  }

  saveDraft() {
    if (!this.hasDraftKeyValue || !this.draftKeyValue) return

    // An empty description and an empty editor both serialise to <p></p>,
    // so "opened it, typed nothing" compares equal and leaves no draft.
    const html = this.editor.getHTML()
    if (html === this.savedHTML) {
      localStorage.removeItem(this.draftKeyValue)
    } else {
      localStorage.setItem(this.draftKeyValue, html)
    }
  }

  restoreDraft() {
    if (!this.hasDraftKeyValue || !this.draftKeyValue) return

    const draft = localStorage.getItem(this.draftKeyValue)
    if (draft === null) return

    this.editor.commands.setContent(draft, true)
    this.inputTarget.value = this.editor.getHTML()
    this.editor.commands.focus('end')
  }

  // Save (the form's submit) and Cancel both end the draft.
  clearDraft() {
    this.draftEnded = true
    if (this.hasDraftKeyValue && this.draftKeyValue) localStorage.removeItem(this.draftKeyValue)
  }

  // A save that failed (such as offline) leaves the text unsaved again.
  submitted(event) {
    if (event.detail.success) return

    this.draftEnded = false
    this.saveDraft()
  }

  syncOnSubmit() {
    if (this.editor) {
      this.inputTarget.value = this.editor.getHTML()
    }
  }

  handleLinkShortcut(event) {
    // Ctrl/Cmd+Enter saves (trello.com/shortcuts: "Save text").
    if ((event.metaKey || event.ctrlKey) && event.key === 'Enter' && this.formEl) {
      event.preventDefault()
      this.formEl.requestSubmit()
      return
    }

    const isLinkShortcut = (event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k'
    if (!isLinkShortcut) return

    event.preventDefault()
    this.openLinkMenu()
  }

  openLinkMenu() {
    // Pre-fill "Text to display" with whatever's currently selected
    const { from, to } = this.editor.state.selection
    const selectedText = this.editor.state.doc.textBetween(from, to, ' ')

    const textInput = document.getElementById('link-text-input')
    const urlInput  = document.getElementById('link-url-input')
    if (textInput) textInput.value = selectedText
    if (urlInput)  urlInput.value  = ''

    // Show the menu (close any others first)
    this.closeAllMenus()
    this.linkMenuTarget.classList.remove('hidden')

    // Focus the URL field — natural next step is for the user to paste/type a URL
    setTimeout(() => urlInput?.focus(), 0)
  }

  // -- Heading menu --
  toggleHeadingMenu(e) { e.stopPropagation(); this.toggleMenu(this.headingMenuTarget) }
  setHeading(e) {
    e.preventDefault()
    const level = parseInt(e.currentTarget.dataset.level, 10)
    if (level === 0) {
      this.editor.chain().focus().setParagraph().run()
    } else {
      this.editor.chain().focus().toggleHeading({ level }).run()
    }
    this.closeAllMenus()
  }

  // -- Basic formatting --
  toggleBold()       { this.editor.chain().focus().toggleBold().run() }
  toggleItalic()     { this.editor.chain().focus().toggleItalic().run() }
  toggleStrike()     { this.editor.chain().focus().toggleStrike().run() }
  toggleCode()       { this.editor.chain().focus().toggleCode().run() }
  clearFormatting()  { this.editor.chain().focus().clearNodes().unsetAllMarks().run() }

  // -- Lists --
  toggleBulletList()  { this.editor.chain().focus().toggleBulletList().run() }
  toggleOrderedList() { this.editor.chain().focus().toggleOrderedList().run() }

  // -- More menu --
  toggleMoreMenu(e) { e.stopPropagation(); this.toggleMenu(this.moreMenuTarget) }

  // -- Link menu --
  toggleLinkMenu(e) {
    e.stopPropagation()
    if (this.linkMenuTarget.classList.contains('hidden')) {
      this.openLinkMenu()
    } else {
      this.linkMenuTarget.classList.add('hidden')
    }
  }

  setLink() {
    const url  = document.getElementById('link-url-input')?.value
    const text = document.getElementById('link-text-input')?.value
    if (!url) return
    if (text) {
      this.editor.chain().focus().insertContent(`<a href="${url}">${text}</a>`).run()
    } else {
      this.editor.chain().focus().setLink({ href: url }).run()
    }
    this.closeAllMenus()
  }

  // -- Image menu --
  toggleImageMenu(e) { e.stopPropagation(); this.toggleMenu(this.imageMenuTarget) }
  setImage() {
    const url = document.getElementById('image-url-input')?.value
    if (!url) return
    this.editor.chain().focus().setImage({ src: url }).run()
    this.closeAllMenus()
  }

  triggerFilePicker(event) {
    event.preventDefault()
    this.fileInputTarget.click()
  }

  async uploadImage(event) {
    const file = event.target.files[0]
    if (!file) return

    const cardId = event.target.dataset.cardId
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content || ''

    const formData = new FormData()
    formData.append('file', file)

    try {
      const response = await fetch(`/cards/${cardId}/attachments`, {
        method: 'POST',
        headers: { 'X-CSRF-Token': csrfToken, 'Accept': 'application/json' },
        body: formData,
      })

      // Refused with a message of its own: the board has been closed.
      if (response.headers.get("Content-Type")?.startsWith("text/vnd.turbo-stream.html")) {
        window.Turbo.renderStreamMessage(await response.text())
        event.target.value = ''
        this.closeAllMenus()
        return
      }

      if (!response.ok) throw new Error(`Upload failed: ${response.status}`)

      const data = await response.json()

      // Insert the uploaded image into the editor at the current cursor.
      this.editor.chain().focus().setImage({ src: data.url, alt: data.filename }).run()

      // Reset the file input so picking the same file twice still triggers change.
      event.target.value = ''
      this.closeAllMenus()
    } catch (err) {
      console.error('Image upload failed:', err)
      alert('Could not upload image. Please try again.')
    }
  }

  // -- Insert menu --
  toggleInsertMenu(e)  { e.stopPropagation(); this.toggleMenu(this.insertMenuTarget) }
  addDivider()         { this.editor.chain().focus().setHorizontalRule().run(); this.closeAllMenus() }
  toggleBlockquote()   { this.editor.chain().focus().toggleBlockquote().run(); this.closeAllMenus() }
  toggleCodeBlock()    { this.editor.chain().focus().toggleCodeBlock().run(); this.closeAllMenus() }

  // -- Helpers --
  toggleMenu(menuEl) {
    const wasHidden = menuEl.classList.contains('hidden')
    this.closeAllMenus()
    if (wasHidden) menuEl.classList.remove('hidden')
  }

  closeAllMenus(event) {
    // If event came from inside a menu, leave it alone (button inside menu).
    if (event && event.target.closest('[data-tiptap-target$="Menu"]')) return

    const menus = [
      this.hasHeadingMenuTarget && this.headingMenuTarget,
      this.hasMoreMenuTarget    && this.moreMenuTarget,
      this.hasLinkMenuTarget    && this.linkMenuTarget,
      this.hasImageMenuTarget   && this.imageMenuTarget,
      this.hasInsertMenuTarget  && this.insertMenuTarget,
    ].filter(Boolean)

    menus.forEach(m => m.classList.add('hidden'))
  }
}
