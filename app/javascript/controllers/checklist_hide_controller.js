import { Controller } from "@hotwired/stimulus"

// Trello's "Hide checked items" on a checklist. Remembered per checklist in
// localStorage; re-applied whenever the checklist re-renders (adding or
// ticking an item replaces it, reconnecting this controller).
export default class extends Controller {
  static targets = ["button"]
  static values = { key: String }

  connect() {
    this.apply()
  }

  toggle() {
    const hiding = localStorage.getItem(this.keyValue) !== "1"
    localStorage.setItem(this.keyValue, hiding ? "1" : "0")
    this.apply()
  }

  apply() {
    const hiding = localStorage.getItem(this.keyValue) === "1"
    this.element.querySelectorAll('[data-checklist-item-completed="true"]').forEach((item) => {
      item.style.display = hiding ? "none" : ""
    })
    if (this.hasButtonTarget) {
      this.buttonTarget.textContent = hiding ? `Show checked items (${this.buttonTarget.dataset.done})` : "Hide checked items"
    }
  }
}
