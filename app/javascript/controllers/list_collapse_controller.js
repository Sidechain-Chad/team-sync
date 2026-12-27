import { Controller } from "@hotwired/stimulus"

// Trello's collapsed list: a narrow strip showing the list's name and card
// count; clicking it expands the list again. Remembered per list in this
// browser, and re-applied when the list re-renders (broadcasts replace it).
export default class extends Controller {
  static targets = ["strip", "full", "count", "stripCount"]
  static values = { id: String }

  connect() {
    this.apply(localStorage.getItem(this.key) === "1")
  }

  // The header's count is replaced live as cards come and go, but the strip
  // is what shows while collapsed: copy each new count across.
  countTargetConnected(count) {
    if (this.hasStripCountTarget) this.stripCountTarget.textContent = count.textContent.trim()
  }

  collapse() {
    localStorage.setItem(this.key, "1")
    this.apply(true)
  }

  expand() {
    localStorage.removeItem(this.key)
    this.apply(false)
  }

  apply(collapsed) {
    this.fullTarget.style.display = collapsed ? "none" : ""
    this.stripTarget.classList.toggle("hidden", !collapsed)
    this.stripTarget.classList.toggle("flex", collapsed)
    // Inline width: the list's own w-72 class would otherwise win.
    this.element.style.width = collapsed ? "2.75rem" : ""
  }

  get key() {
    return `teamsync:list-collapsed:${this.idValue}`
  }
}
