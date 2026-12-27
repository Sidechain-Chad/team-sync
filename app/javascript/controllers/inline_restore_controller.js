import { Controller } from "@hotwired/stimulus"

// On a turbo-frame that swaps its display for an inline editor (a comment's
// body; a board, list, card or checklist title; a checklist item): remembers what the frame showed before the editor loaded, and puts
// it back on an `inline-restore:cancel` event — so abandoning an edit needs
// no request and can't lose anything.
export default class extends Controller {
  connect() {
    this.original = null
    this.remember = (event) => {
      if (event.target === this.element && this.original === null) this.original = this.element.innerHTML
    }
    this.restore = () => {
      if (this.original === null) return
      this.element.removeAttribute("src")
      this.element.innerHTML = this.original
      this.original = null
    }
    this.element.addEventListener("turbo:before-frame-render", this.remember)
    this.element.addEventListener("inline-restore:cancel", this.restore)
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-frame-render", this.remember)
    this.element.removeEventListener("inline-restore:cancel", this.restore)
  }
}
