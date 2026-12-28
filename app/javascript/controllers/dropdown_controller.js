import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["menu", "trigger"]
  // float: Trello-style popover placement for the card modal. The menu is
  // pinned (position: fixed) right under its trigger when it opens, so the
  // card's scrolling column can't clip it and no hand-tuned top/left offsets
  // are needed; it shifts left/up only as far as it takes to stay on screen.
  // align: "start" lines its left edge up with the trigger's, "end" its right.
  static values = { float: Boolean, align: { type: String, default: "start" } }

  // The keydown listener is bound to THIS element, not the document, and that
  // placement is the whole design. keyboard_controller.js already owns a
  // document-level Esc chain (help overlay → filter popover → card modal);
  // two document-level listeners would race on registration order, which is
  // DOM order, which is not something a view author should have to reason
  // about. Listening on the element means Esc only reaches us when focus is
  // inside this dropdown, and stopPropagation() then keeps the same keystroke
  // from bubbling on to the document chain — so Esc inside a popover opened
  // from the card modal closes the popover and leaves the modal alone.
  connect() {
    this.boundEscape = this.escape.bind(this)
    this.element.addEventListener("keydown", this.boundEscape)
    this.syncExpanded()
  }

  disconnect() {
    this.element.removeEventListener("keydown", this.boundEscape)
    this.stopFollowing()
  }

  // ---- floating placement (float value) ----

  place() {
    if (!this.floatValue || this.menuTarget.classList.contains("hidden")) return

    const menu = this.menuTarget
    const anchor = (this.hasTriggerTarget ? this.triggerTarget : this.element).getBoundingClientRect()
    const gap = 6
    const margin = 8

    Object.assign(menu.style, {
      position: "fixed", top: "0px", left: "0px", right: "auto", bottom: "auto",
      marginTop: "0px", maxHeight: `${window.innerHeight - margin * 2}px`, overflowY: "auto"
    })
    const { width, height } = menu.getBoundingClientRect()

    let left = this.alignValue === "end" ? anchor.right - width : anchor.left
    left = Math.max(margin, Math.min(left, window.innerWidth - width - margin))

    let top = anchor.bottom + gap
    if (top + height > window.innerHeight - margin) top = Math.max(margin, window.innerHeight - height - margin)

    menu.style.left = `${Math.round(left)}px`
    menu.style.top = `${Math.round(top)}px`
  }

  // Keep it under its trigger while the card scrolls or the window resizes.
  // Whatever closed the menu (this controller, closeOtherDropdowns from
  // another one, a stream replace), the next event notices and lets go.
  startFollowing() {
    if (!this.floatValue || this.following) return
    this.following = () => {
      if (!this.element.isConnected || this.menuTarget.classList.contains("hidden")) return this.stopFollowing()
      this.place()
    }
    window.addEventListener("resize", this.following)
    window.addEventListener("scroll", this.following, true)
  }

  stopFollowing() {
    if (!this.following) return
    window.removeEventListener("resize", this.following)
    window.removeEventListener("scroll", this.following, true)
    this.following = null
  }

  opened() {
    this.place()
    this.startFollowing()
    this.focusField()
    this.refreshFrames()
    // "dropdown:opened", for pinned_lists_controller.js: a menu opened in a
    // list that is partly under a pinned list scrolls that list into view.
    this.dispatch("opened")
  }

  // Lazy frames that show what others can change (the list menu's Move list and
  // Move all cards pickers, the bell's notifications) load once, then go stale.
  // Tagged data-refresh-on-open, they reload each time the menu opens after
  // their first load, whether or not the last one worked.
  refreshFrames() {
    this.menuTarget.querySelectorAll("turbo-frame[data-refresh-on-open]:not([busy])").forEach((frame) => frame.reload())
  }

  // The popover header's × (cards/_popover_header): close, and hand focus
  // back to what opened it.
  dismiss(event) {
    event?.preventDefault()
    this.close()
    if (this.hasTriggerTarget) this.triggerTarget.focus()
  }

  toggle(event) {
    event.preventDefault()
    event.stopPropagation()

    const willOpen = this.menuTarget.classList.contains("hidden")

    if (willOpen) {
      this.closeOtherDropdowns()
      this.closeOpenDescriptionEditor()
    }

    this.menuTarget.classList.toggle("hidden")
    this.syncExpanded()
    if (willOpen) this.opened()
  }

  // Trello popovers that exist to take a value (Add checklist, Location) open
  // with their field focused — and selected, so "Checklist" can be typed over
  // or accepted with Enter. Opt-in per field with data-dropdown-focus; menus
  // of plain links/buttons are left alone.
  focusField() {
    const field = this.menuTarget.querySelector("[data-dropdown-focus]")
    if (!field) return

    field.focus()
    if (typeof field.select === "function") field.select()
  }

  // Used by inputs (e.g. the top-nav search) where calling toggle() would
  // preventDefault on the focus event and stop the input from focusing.
  // No preventDefault here, and no toggle behaviour — only opens. Closing
  // still happens via the document-level hide() listener.
  open() {
    if (!this.menuTarget.classList.contains("hidden")) return
    this.closeOtherDropdowns()
    this.closeOpenDescriptionEditor()
    this.menuTarget.classList.remove("hidden")
    this.syncExpanded()
    this.opened()
  }

  // Unconditional close. Used when something inside the dropdown is
  // clicked but doesn't trigger a full page navigation (e.g. a search
  // result that opens a card in the modal turbo-frame).
  close() {
    this.menuTarget.classList.add("hidden")
    this.syncExpanded()
  }

  // For popovers holding a create form (Add checklist): close and reset once
  // the submission lands. Validation failures here also answer 200 with only
  // a flash (see ChecklistsController#create), so this closes on those too;
  // the flash says what was wrong.
  closeAfterSubmit(event) {
    if (!event.detail.success) return

    event.target.reset?.()
    this.close()
  }

  hide(event) {
    if (this.element.contains(event.target)) return
    this.menuTarget.classList.add("hidden")
    this.syncExpanded()
  }

  // Esc closes the open dropdown and puts focus back on the trigger —
  // without that last part a keyboard user is dumped at the top of the
  // document. Click-outside (hide) deliberately does NOT move focus: the
  // pointer already put focus wherever the user clicked.
  escape(event) {
    if (event.key !== "Escape") return
    if (this.menuTarget.classList.contains("hidden")) return

    event.preventDefault()
    event.stopPropagation()

    this.menuTarget.classList.add("hidden")
    this.syncExpanded()
    if (this.hasTriggerTarget) this.triggerTarget.focus()
  }

  // aria-expanded has to be updated on EVERY path that shows or hides the
  // menu — toggle, open, close, hide, escape, and the cross-dropdown close
  // below. A stale "true" on a closed menu is worse than no attribute at all,
  // so this is one helper rather than six inline setAttribute calls.
  syncExpanded() {
    if (!this.hasTriggerTarget) return
    const open = !this.menuTarget.classList.contains("hidden")
    this.triggerTarget.setAttribute("aria-expanded", open ? "true" : "false")
  }

  closeOtherDropdowns() {
    document.querySelectorAll('[data-controller~="dropdown"]').forEach((el) => {
      if (el === this.element) return
      const menu = el.querySelector('[data-dropdown-target="menu"]')
      if (menu) menu.classList.add("hidden")
      // Reach for the other dropdown's trigger directly rather than its
      // controller instance: this already manipulates its menu the same way,
      // and going through the application registry for one attribute would be
      // the only place in this file that needs it.
      const trigger = el.querySelector('[data-dropdown-target="trigger"]')
      if (trigger) trigger.setAttribute("aria-expanded", "false")
    })
  }

  // If the description is currently in edit mode, click its Cancel link
  // so the TipTap editor collapses back to read mode. Mirrors Trello —
  // opening a popover discards an in-progress description edit.
  // Opening another popover leaves the description editor the way Escape
  // does: closed, with any unsaved text kept as a draft (tiptap_controller
  // #stashAndClose). It used to click the editor's Cancel link, silently
  // throwing away whatever had been typed.
  closeOpenDescriptionEditor() {
    const editor = document.querySelector('[data-controller~="tiptap"]')
    if (!editor) return
    editor.dispatchEvent(new CustomEvent("tiptap:stash"))
  }
}
