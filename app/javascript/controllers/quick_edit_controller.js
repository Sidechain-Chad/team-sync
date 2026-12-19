import { Controller } from "@hotwired/stimulus"

// Trello's quick card editor (cards/quick_edit): sits over the card's tile,
// title focused with its text selected; Enter saves. Closing empties the
// quick_edit frame it was loaded into.
export default class extends Controller {
  static targets = ["editor", "form", "title"]
  static values = { cardId: String }

  connect() {
    this.position()
    this.titleTarget.focus()
    this.titleTarget.select()
  }

  // Over the tile, like Trello; the action buttons go right of the title,
  // or the whole editor shifts left when there isn't room.
  position() {
    const tile = document.getElementById(`card_${this.cardIdValue}`)
    const rect = tile ? tile.getBoundingClientRect() : { top: 80, left: 16 }
    const width = this.editorTarget.offsetWidth
    const left = Math.max(8, Math.min(rect.left, window.innerWidth - width - 8))
    const top = Math.max(8, Math.min(rect.top, window.innerHeight - this.editorTarget.offsetHeight - 8))
    this.editorTarget.style.left = `${left}px`
    this.editorTarget.style.top = `${top}px`
  }

  save() {
    if (this.titleTarget.value.trim() === "") return
    this.formTarget.requestSubmit()
  }

  backdrop(event) {
    if (event.target === this.element) this.close()
  }

  close() {
    const frame = this.element.closest("turbo-frame")
    // After the click that triggered this has done its job (a link into the
    // modal frame is followed by Turbo on the same click).
    setTimeout(() => {
      frame?.removeAttribute("src")
      frame?.replaceChildren()
    }, 0)
  }
}
