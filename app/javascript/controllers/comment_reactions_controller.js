import { Controller } from "@hotwired/stimulus"

// Marks the reaction chips the viewer has added (aria-pressed), since the
// comment partial is broadcast without a session. The viewer comes from
// #comment_viewer (cards/show, request context); re-runs whenever a broadcast
// replaces the comment.
export default class extends Controller {
  static targets = ["chip"]

  chipTargetConnected(chip) {
    const viewer = document.getElementById("comment_viewer")?.dataset.userId
    const ids = (chip.dataset.reactorIds || "").split(",")
    chip.setAttribute("aria-pressed", String(!!viewer && ids.includes(viewer)))
  }
}
