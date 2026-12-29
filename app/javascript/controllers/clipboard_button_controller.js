import { Controller } from "@hotwired/stimulus"

// A button that copies a link and says so for a moment (Trello's quick card
// editor Copy link; a comment's Copy link). A value starting with "/" is a
// path, made absolute here: comments are broadcast without a request, so they
// can only render paths.
export default class extends Controller {
  static values = { text: String, done: { type: String, default: "Link copied" } }
  static targets = ["label"]

  copy() {
    const text = this.textValue.startsWith("/") ? location.origin + this.textValue : this.textValue
    navigator.clipboard?.writeText(text)
    this.element.dataset.copied = text

    const label = this.hasLabelTarget ? this.labelTarget : this.element
    this.original ??= label.textContent
    label.textContent = this.doneValue
    this.element.dataset.done = "" // for a label that's otherwise hidden (a comment's)
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      label.textContent = this.original
      delete this.element.dataset.done
    }, 2000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
