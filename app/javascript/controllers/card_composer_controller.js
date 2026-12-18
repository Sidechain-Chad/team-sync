import { Controller } from "@hotwired/stimulus"

// Bottom-of-list "Add a card" composer, held to Trello's behaviour:
//
//   * Enter adds the card (Shift+Enter is a newline, matching the gap
//     composer in gap_insert_controller.js).
//   * Enter on a blank title closes the composer (Trello does the same), and
//     the Add card button ignores a blank title. Neither reaches the server,
//     whose blank branch is a full-page redirect with a flash.
//   * Escape, the X and a click anywhere outside close it, by swapping the
//     closed-state <template> back into the turbo-frame. No request.
//   * After a successful add, cards/create.turbo_stream.erb renders a fresh
//     composer into the same frame; connect() focuses it and keeps it in view,
//     so cards can be typed one after another.
//
// `submitting` stops a held or double-tapped Enter sending the same title
// twice while the first request is still in flight. It is reset on
// turbo:submit-end, which covers the failure path too (on success this
// instance is replaced anyway).
export default class extends Controller {
  static targets = ["form", "input", "closed"]

  connect() {
    this.submitting = false
    this.onOutsideClick = this.onOutsideClick.bind(this)
    document.addEventListener("mousedown", this.onOutsideClick, true)

    this.inputTarget.focus()
    this.element.scrollIntoView({ block: "nearest" })
  }

  disconnect() {
    document.removeEventListener("mousedown", this.onOutsideClick, true)
  }

  enter(event) {
    if (event.shiftKey || event.isComposing) return

    event.preventDefault()
    if (this.submitting) return
    if (this.blank) return this.close()

    this.formTarget.requestSubmit()
  }

  // Covers the Add card button as well as Enter.
  guard(event) {
    if (this.blank || this.submitting) {
      event.preventDefault()
      this.inputTarget.focus()
      return
    }

    this.submitting = true
  }

  submitted() {
    this.submitting = false
  }

  close(event) {
    event?.preventDefault()

    const frame = this.element.closest("turbo-frame")
    if (!frame) return

    frame.replaceChildren(this.closedTarget.content.cloneNode(true))
  }

  onOutsideClick(event) {
    if (this.element.contains(event.target)) return

    this.close()
  }

  get blank() {
    return this.inputTarget.value.trim() === ""
  }
}
