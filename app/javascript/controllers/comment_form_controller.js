import { Controller } from "@hotwired/stimulus"

// The card's comment box, held to Trello:
//
//   * Enter is a newline; Ctrl/Cmd+Enter posts (as does the Send button).
//   * A blank comment is never sent (the server would only answer with a
//     "Content can't be blank" flash).
//   * Unfinished text is kept as a draft in localStorage under draftKey, so it
//     survives closing the card or reloading. Posting clears it, and a post
//     that fails (such as offline) puts it back. After a post
//     CommentsController#create re-renders this form, and connect() runs again
//     on the fresh, empty markup.
export default class extends Controller {
  static targets = ["input", "toolbar", "submitButton"]
  static values = { draftKey: String }

  connect() {
    this.reset()
    this.restoreDraft()
  }

  // Expand when user clicks the text area
  expand() {
    this.inputTarget.rows = 3
    this.toolbarTarget.classList.remove("hidden")
  }

  // Check if we should collapse when clicking elsewhere
  clickOutside(event) {
    // If click is inside the form, do nothing
    if (this.element.contains(event.target)) return

    // If there is text typed, do NOT collapse (prevent data loss)
    if (this.blank === false) return

    // Otherwise, shrink back
    this.reset()
  }

  reset() {
    this.inputTarget.rows = 1
    this.toolbarTarget.classList.add("hidden")
  }

  // keydown on the textarea. Plain Enter falls through to the browser
  // (newline); only the Ctrl/Cmd chord posts.
  submitOnEnter(event) {
    if (event.key !== "Enter" || !(event.ctrlKey || event.metaKey)) return

    event.preventDefault()
    this.element.requestSubmit(this.submitButtonTarget)
  }

  // submit on the form: covers Ctrl+Enter and the Send button alike.
  guard(event) {
    if (this.blank) {
      event.preventDefault()
      this.inputTarget.focus()
      return
    }

    this.clearDraft()
  }

  submitted(event) {
    if (!event.detail.success) this.saveDraft()
  }

  saveDraft() {
    if (!this.draftKeyValue) return

    if (this.blank) {
      localStorage.removeItem(this.draftKeyValue)
    } else {
      localStorage.setItem(this.draftKeyValue, this.inputTarget.value)
    }
  }

  restoreDraft() {
    if (!this.draftKeyValue) return

    const draft = localStorage.getItem(this.draftKeyValue)
    if (draft === null) return

    this.inputTarget.value = draft
    this.expand()
  }

  clearDraft() {
    if (this.draftKeyValue) localStorage.removeItem(this.draftKeyValue)
  }

  get blank() {
    return this.inputTarget.value.trim() === ""
  }
}
