import { Controller } from "@hotwired/stimulus"

// A comment's Copy link (comments/_comment) is the card's address with
// #comment_<id> on the end. Opening it renders the board and then loads the
// card into the modal frame, too late for the browser's own jump to the
// anchor, so when the card's conversation column arrives this scrolls the
// comment into view and highlights it for a moment.
export default class extends Controller {
  static classes = ["highlight"]

  connect() {
    const id = decodeURIComponent(location.hash.slice(1))
    if (!id.startsWith("comment_")) return

    const comment = this.element.querySelector(`#${CSS.escape(id)}`)
    if (!comment) return

    comment.scrollIntoView({ block: "center" })
    comment.classList.add(...this.highlightClasses)
    this.timer = setTimeout(() => comment.classList.remove(...this.highlightClasses), 3000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
