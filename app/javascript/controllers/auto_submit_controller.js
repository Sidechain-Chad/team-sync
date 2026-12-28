import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  initialize() {
    this.changed = new Set() // boxes changed here and not saved yet
  }

  submit(event) {
    this.changed.add(event.target)
    this.element.requestSubmit()
  }

  // Leaves out boxes that weren't changed here. What they show may be out of
  // date, and sending it would undo what somebody else has saved.
  sendOnlyChanged({ formData }) {
    this.boxes.filter((box) => !this.changed.has(box)).forEach((box) => formData.delete(box.name))
  }

  // A box changes before the server has answered. Not saved, so not changed.
  // A save cancelled by the next one has no `success`: its boxes go with that.
  saved(event) {
    const { success } = event.detail
    if (success === undefined) return
    if (!success) this.boxes.forEach((box) => { box.checked = box.defaultChecked })
    this.changed.clear()
  }

  get boxes() {
    return [...this.element.querySelectorAll("input[type=checkbox]")]
  }
}
