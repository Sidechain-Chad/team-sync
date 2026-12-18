import { Controller } from "@hotwired/stimulus"

// Clicking a label pill or the due date inside a card opens that picker,
// as in Trello. Opens on the next tick, after this click has finished
// reaching the pickers' own click-outside handlers.
export default class extends Controller {
  static values = { button: String }

  open() {
    const dialog = this.element.closest('[data-modal-target="dialog"]') || document
    setTimeout(() => dialog.querySelector(`button[aria-label="${this.buttonValue}"]`)?.click(), 0)
  }
}
