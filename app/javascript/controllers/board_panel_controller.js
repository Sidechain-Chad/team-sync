import { Controller } from "@hotwired/stimulus"

// The board's side panel (Archived items) — Trello's right-hand sidebar.
// Closing empties the "board_panel" frame it was loaded into.
export default class extends Controller {
  close() {
    const frame = this.element.closest("turbo-frame")
    if (!frame) return
    frame.removeAttribute("src")
    frame.innerHTML = ""
  }
}
