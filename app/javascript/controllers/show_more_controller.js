import { Controller } from "@hotwired/stimulus"

// Trello folds a long card description: it shows the top part with a
// "Show more" button under it, and "Show less" folds it again. The button only
// appears when the text is actually cut off, measured again when the box
// changes size (a wider modal) and when an image inside it loads (the folded
// box keeps its height then, so only the load event says the text grew).
export default class extends Controller {
  static targets = ["content", "button"]
  static classes = ["collapsed"]

  connect() {
    this.expanded = false
    this.observer = new ResizeObserver(() => this.measure())
    this.observer.observe(this.contentTarget)
    this.boundMeasure = () => this.measure()
    this.contentTarget.addEventListener("load", this.boundMeasure, true)
    this.measure()
  }

  disconnect() {
    this.observer?.disconnect()
    this.contentTarget.removeEventListener("load", this.boundMeasure, true)
  }

  toggle() {
    this.expanded = !this.expanded
    this.contentTarget.classList.toggle(this.collapsedClass, !this.expanded)
    this.buttonTarget.textContent = this.expanded ? "Show less" : "Show more"
    this.buttonTarget.setAttribute("aria-expanded", this.expanded)
  }

  measure() {
    if (this.expanded) return
    const cut = this.contentTarget.scrollHeight > this.contentTarget.clientHeight + 1
    this.buttonTarget.hidden = !cut
  }
}
