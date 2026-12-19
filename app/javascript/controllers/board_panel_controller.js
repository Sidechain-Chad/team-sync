import { Controller } from "@hotwired/stimulus"

// The board's side panel (Archived items) — Trello's right-hand sidebar.
// Closing empties the "board_panel" frame it was loaded into.
export default class extends Controller {
  static targets = ["tabButton", "tabPanel"]

  // Trello's "Switch to lists" / "Switch to cards".
  tab(event) {
    const name = event.params.tab
    this.tabButtonTargets.forEach((b) => b.setAttribute("aria-selected", String(b.dataset.tab === name)))
    this.tabPanelTargets.forEach((p) => p.classList.toggle("hidden", p.dataset.tab !== name))
  }

  close() {
    const frame = this.element.closest("turbo-frame")
    if (!frame) return
    frame.removeAttribute("src")
    frame.innerHTML = ""
  }
}
