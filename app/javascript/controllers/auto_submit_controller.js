import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  submit() {
    this.element.requestSubmit()
  }

  // A box changes before the server has answered. Not saved, so not changed.
  // Only for a failure: a save cancelled by the next one has no `success`.
  undoIfFailed(event) {
    if (event.detail.success !== false) return
    this.element.querySelectorAll("input[type=checkbox]").forEach((box) => { box.checked = box.defaultChecked })
  }
}
