import { Controller } from "@hotwired/stimulus"

// Trello: press on the board's empty background (not a list or a card) and
// drag to scroll the lists sideways.
export default class extends Controller {
  connect() {
    this.down = this.down.bind(this)
    this.move = this.move.bind(this)
    this.up = this.up.bind(this)
    this.element.addEventListener("pointerdown", this.down)
  }

  disconnect() {
    this.element.removeEventListener("pointerdown", this.down)
    this.up()
  }

  down(event) {
    if (event.button !== 0 || event.target !== this.element) return

    this.startX = event.clientX
    this.startScroll = this.element.scrollLeft
    this.element.style.cursor = "grabbing"
    window.addEventListener("pointermove", this.move)
    window.addEventListener("pointerup", this.up)
    event.preventDefault() // no text selection while dragging
  }

  move(event) {
    this.element.scrollLeft = this.startScroll - (event.clientX - this.startX)
  }

  up() {
    window.removeEventListener("pointermove", this.move)
    window.removeEventListener("pointerup", this.up)
    this.element.style.cursor = ""
  }
}
