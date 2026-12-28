import { Controller } from "@hotwired/stimulus"

// The Share dialog, backdrop included. The answer to anything done in it is Share
// drawn again, so until then it can't be used or closed: two changes at once could
// finish in either order, and an answer would open it again over whatever was
// opened since. When there's no such answer, it stays as it was and says so.
export default class extends Controller {
  static targets = ["dialog", "notice", "error"]

  // The Admin / Member menus and the switch save as soon as they're changed.
  save({ target: { form } }) {
    this.changed = form
    form.requestSubmit()
  }

  saving() {
    this.focused = document.activeElement
    this.busy = true
  }

  // Before the backdrop and the × see it. Escape clicks the × (keyboard_controller).
  click(event) {
    if (!this.busy) return

    event.preventDefault()
    event.stopImmediatePropagation()
  }

  // An error page has no Share in it, so Turbo would leave the board to show it.
  answered(event) {
    if (!event.detail.fetchResponse.succeeded) event.preventDefault()
  }

  // Some other page: signing in, for someone who's been signed out. It's shown
  // instead of the board, where Turbo would put "Content missing" for Share.
  elsewhere(event) {
    if (!event.target.contains(this.element)) return

    event.preventDefault()
    event.detail.visit(event.detail.response)
  }

  async saved({ detail: { success, fetchResponse } }) {
    if (success && await this.arrives(fetchResponse)) return

    this.busy = false
    this.changed?.reset()
    this.changed = null
    this.noticeTargets.forEach((notice) => { notice.hidden = true })
    this.errorTarget.hidden = false
    if (this.dialogTarget.contains(this.focused)) this.focused.focus({ preventScroll: true })
    this.errorTarget.scrollIntoView({ block: "nearest" }) // the dialog can be longer than the screen
  }

  // `success` only means that it started to: the connection can drop part-way.
  arrives(fetchResponse) {
    return fetchResponse.responseHTML.then(() => true, () => false)
  }

  get busy() {
    return this.dialogTarget.inert
  }

  set busy(busy) {
    this.dialogTarget.inert = busy
    this.dialogTarget.ariaBusy = busy
  }
}
