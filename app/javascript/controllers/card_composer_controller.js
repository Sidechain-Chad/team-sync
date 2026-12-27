import { Controller } from "@hotwired/stimulus"
import { createKeyFor } from "create_key"

// Bottom-of-list "Add a card" composer, held to Trello's behaviour:
//
//   * Enter adds the card. Shift+Enter adds it and opens it straight away
//     (trello.com/shortcuts): the `open` field asks cards/create to answer
//     with the card opened instead of a fresh composer.
//   * Enter on a blank title closes the composer (Trello does the same), and
//     the Add card button ignores a blank title. Neither reaches the server,
//     whose blank branch is a full-page redirect with a flash.
//   * Escape, the X and a click outside (bar the connection notice) close it,
//     by swapping the closed-state <template> back into the turbo-frame. No
//     request.
//   * After a successful add, cards/create.turbo_stream.erb renders a fresh
//     composer into the same frame; connect() focuses it and keeps it in view,
//     so cards can be typed one after another.
//
// `submitting` stops a held or double-tapped Enter sending the same title
// twice while the first request is still in flight. It is reset on
// turbo:submit-end, which covers the failure path too (on success this
// instance is replaced anyway).
export default class extends Controller {
  static targets = ["form", "input", "closed", "open", "createKey"]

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
    if (event.isComposing) return

    event.preventDefault()
    if (this.submitting) return
    if (this.blank) return this.close()

    this.openTarget.value = event.shiftKey ? "1" : ""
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
    this.createKeyTarget.value = createKeyFor(this.element, this.inputTarget.value.trim())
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
    // The connection notice turns up uninvited, so answering it isn't leaving.
    if (event.target.closest("[data-controller~='connection-status']")) return

    this.close()
  }

  get blank() {
    return this.inputTarget.value.trim() === ""
  }
}
