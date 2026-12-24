import { Controller } from "@hotwired/stimulus"

// Trello's attachment viewer (cards/show, cards/_attachment): clicking a
// thumbnail opens the file full-screen in a native modal <dialog>, with
// Previous / Next (and the arrow keys) stepping through the card's files.
//
// Every key pressed in the viewer stops here. keyboard_controller listens on
// the document, so without this Escape would close the card under the viewer
// and a letter would fire a card shortcut (c archives the card).
//
// Each row is read when it is shown, never cached: a rename replaces the row.
export default class extends Controller {
  static targets = ["item", "dialog", "image", "empty", "name", "meta", "open", "download", "previous", "next"]

  open(event) {
    const item = event.currentTarget.closest('[data-attachment-viewer-target="item"]')
    this.index = Math.max(0, this.itemTargets.indexOf(item))
    this.show()
    this.dialogTarget.showModal()
  }

  close() {
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  // Leave nothing loading behind a closed viewer.
  closed() {
    this.imageTarget.removeAttribute("src")
  }

  previous() {
    this.step(-1)
  }

  next() {
    this.step(1)
  }

  step(by) {
    const count = this.itemTargets.length
    if (count < 2) return
    this.index = (this.index + by + count) % count
    this.show()
  }

  keydown(event) {
    event.stopPropagation()
    if (event.key === "Escape") {
      event.preventDefault()
      this.close()
    } else if (event.key === "ArrowLeft") {
      event.preventDefault()
      this.previous()
    } else if (event.key === "ArrowRight") {
      event.preventDefault()
      this.next()
    }
  }

  // A click on the empty dark area closes it, like Trello; a click on the
  // picture, its name or a control does not.
  backdrop(event) {
    if (event.target.closest("button, a, img, h2, p, i")) return
    this.close()
  }

  show() {
    const item = this.itemTargets[this.index]
    if (!item) return this.close()

    const { name, meta, src, open, download } = item.dataset
    this.nameTarget.textContent = name
    this.metaTarget.textContent = meta
    this.openTarget.href = open
    this.downloadTarget.href = download

    if (src) {
      this.imageTarget.src = src
      this.imageTarget.alt = name
      this.imageTarget.classList.remove("hidden")
      this.emptyTarget.classList.add("hidden")
    } else {
      this.imageTarget.removeAttribute("src")
      this.imageTarget.classList.add("hidden")
      this.emptyTarget.classList.remove("hidden")
    }

    const several = this.itemTargets.length > 1
    this.previousTarget.hidden = !several
    this.nextTarget.hidden = !several
  }
}
