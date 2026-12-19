import { Controller } from "@hotwired/stimulus"

// Trello's Create board form keeps Create disabled until there's a title.
export default class extends Controller {
  static targets = ["title", "submit", "hint"]

  connect() {
    this.sync()
  }

  sync() {
    const missing = this.titleTarget.value.trim() === ""
    this.submitTarget.disabled = missing
    this.hintTarget.classList.toggle("hidden", !missing)
  }
}
