import { Controller } from "@hotwired/stimulus"

// The comment editor (comments/edit): Ctrl/Cmd+Enter saves, Escape or
// Discard abandons. Escape is stopped here so the board's Escape (leave the
// field / close the card) doesn't also act. A blank save is refused on the
// client, like posting a blank comment.
export default class extends Controller {
  static targets = ["input"]

  connect() {
    const input = this.inputTarget
    input.focus()
    input.setSelectionRange(input.value.length, input.value.length)
  }

  keydown(event) {
    if (event.key === "Escape") {
      event.preventDefault()
      event.stopPropagation()
      this.discard()
    } else if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) {
      event.preventDefault()
      if (this.inputTarget.value.trim() !== "") this.element.requestSubmit()
    }
  }

  discard() {
    this.element.closest("turbo-frame")?.dispatchEvent(new CustomEvent("inline-restore:cancel"))
  }
}
