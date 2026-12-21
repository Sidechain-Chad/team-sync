import { Controller } from "@hotwired/stimulus"

// A read-only link field with a Copy button (Trello's board Print, export,
// and share > Link to this board).
export default class extends Controller {
  static targets = ["field", "done"]

  select() {
    this.fieldTarget.select()
  }

  copy() {
    navigator.clipboard?.writeText(this.fieldTarget.value)
    this.fieldTarget.select()
    this.doneTarget.classList.remove("hidden")
  }
}
