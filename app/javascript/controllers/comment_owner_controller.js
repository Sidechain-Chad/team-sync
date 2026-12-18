import { Controller } from "@hotwired/stimulus"

// Shows a comment's Edit/Delete only to its author. Comments are broadcast
// without a session, so the partial renders these controls for everyone,
// hidden, and this decides on connect — which also re-runs whenever a
// broadcast replaces the comment. The viewer comes from #comment_viewer,
// rendered by cards/show in request context.
export default class extends Controller {
  // mode "owner" (default): show to the author (Edit/Delete). "other": show
  // to everyone else (Reply).
  static values = { authorId: String, mode: { type: String, default: "owner" } }

  connect() {
    const viewer = document.getElementById("comment_viewer")?.dataset.userId
    const mine = !!viewer && viewer === this.authorIdValue
    const show = this.modeValue === "other" ? !!viewer && !mine : mine
    this.element.classList.toggle("hidden", !show)
    this.element.classList.toggle("flex", show)
  }
}
