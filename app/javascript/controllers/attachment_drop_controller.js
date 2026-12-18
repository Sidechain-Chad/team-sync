import { Controller } from "@hotwired/stimulus"

// Trello: drop files anywhere on an open card to attach them. Hands the
// dropped files to the card's own Attach form (cards/show) and submits it,
// so validation, activity and notifications are exactly the Attach flow's.
export default class extends Controller {
  static targets = ["overlay"]

  connect() {
    this.depth = 0
    this.enter = this.enter.bind(this)
    this.over = this.over.bind(this)
    this.leave = this.leave.bind(this)
    this.drop = this.drop.bind(this)
    this.element.addEventListener("dragenter", this.enter)
    this.element.addEventListener("dragover", this.over)
    this.element.addEventListener("dragleave", this.leave)
    this.element.addEventListener("drop", this.drop)
  }

  disconnect() {
    this.element.removeEventListener("dragenter", this.enter)
    this.element.removeEventListener("dragover", this.over)
    this.element.removeEventListener("dragleave", this.leave)
    this.element.removeEventListener("drop", this.drop)
  }

  hasFiles(event) {
    return [...(event.dataTransfer?.types || [])].includes("Files")
  }

  enter(event) {
    if (!this.hasFiles(event)) return
    event.preventDefault()
    this.depth++
    this.overlayTarget.classList.remove("hidden")
  }

  over(event) {
    if (this.hasFiles(event)) event.preventDefault()
  }

  leave() {
    this.depth = Math.max(0, this.depth - 1)
    if (this.depth === 0) this.overlayTarget.classList.add("hidden")
  }

  drop(event) {
    if (!this.hasFiles(event)) return
    event.preventDefault()
    this.depth = 0
    this.overlayTarget.classList.add("hidden")

    const input = this.element.querySelector('input[type="file"][name="card[attachments][]"]')
    if (!input) return
    input.files = event.dataTransfer.files
    input.form.requestSubmit()
  }
}
