import { Controller } from "@hotwired/stimulus"

// Shows a comment's Edit/Delete only to its author. Comments are broadcast
// without a session, so the partial renders these controls for everyone,
// hidden, and this decides on connect — which also re-runs whenever a
// broadcast replaces the comment. The viewer comes from #comment_viewer,
// rendered by cards/show in request context.
export default class extends Controller {
  static values = { authorId: String }

  connect() {
    const viewer = document.getElementById("comment_viewer")?.dataset.userId
    const mine = viewer && viewer === this.authorIdValue
    this.element.classList.toggle("hidden", !mine)
    this.element.classList.toggle("flex", !!mine)
  }
}
