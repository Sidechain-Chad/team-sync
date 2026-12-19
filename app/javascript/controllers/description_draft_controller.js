import { Controller } from "@hotwired/stimulus"

// Shows Trello's "Unsaved changes" badge on the read-only card description
// when the editor was left with Escape and a draft is waiting in
// localStorage (written by tiptap_controller.js under the same key).
// Reopening the editor restores the draft; Save or Cancel clears it.
export default class extends Controller {
  static targets = ["badge"]
  static values = { key: String }

  connect() {
    const hasDraft = localStorage.getItem(this.keyValue) !== null
    this.badgeTarget.classList.toggle("hidden", !hasDraft)
  }
}
