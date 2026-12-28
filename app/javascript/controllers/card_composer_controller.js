import { Controller } from "@hotwired/stimulus"
import { createKeyFor } from "create_key"

// Bottom-of-list "Add a card" composer, held to Trello's behaviour:
//
//   * Enter adds the card. Shift+Enter adds it and opens it straight away
//     (trello.com/shortcuts): the `open` field asks cards/create to answer
//     with the card opened instead of a fresh composer.
//   * Enter on a blank title closes the composer (Trello does the same), and
//     the Add card button ignores a blank title. Neither reaches the server,
//     whose blank branch is a full-page redirect with a flash.
//   * Escape, the X and a click outside (bar the connection notice) close it,
//     by swapping the closed-state <template> back into the turbo-frame. No
//     request.
//   * After a successful add, cards/create.turbo_stream.erb renders a fresh
//     composer into the same frame; connect() focuses it and keeps it in view,
//     so cards can be typed one after another.
//
//   * If the card can't be added, the box stays as it is and says so.
//   * A teammate's change can re-render the whole list. The composer moves into
//     the new copy as it is: same text, caret, focus and any save under way.
//
// `submitting` stops a held or double-tapped Enter sending the same title
// twice while the first request is still in flight. It is reset on
// turbo:submit-end, which covers the failure path too (on success this
// instance is replaced anyway).

// Composers whose list was taken off the board, by the id of the frame they
// were in, until its new copy is there.
const carried = new Map()

// Where the focus was in a composer, noted just before each stream renders:
// once its list has been taken out, it's gone.
let focus = null

document.addEventListener("turbo:before-stream-render", (event) => {
  const render = event.detail.render
  event.detail.render = async (stream) => {
    focus = noteFocus()
    await render(stream)
    // A moved list is taken out by one stream and put back by another.
    putCarriedBack()
    focus = null
  }
})

function noteFocus() {
  const element = document.activeElement
  const composer = element?.closest("[data-controller~='card-composer']")
  const list = composer?.closest("[data-list-id]")
  // From the bottom, where the composer is, as cards may be added above it.
  return list && { composer, element, list: list.id, fromBottom: list.scrollHeight - list.scrollTop, at: performance.now() }
}

function putCarriedBack() {
  carried.forEach(({ composer, board, focus }, id) => {
    // Without its board, it's the whole page that has gone.
    if (!board.isConnected) return carried.delete(id)

    const frame = document.getElementById(id)
    if (!frame) return

    carried.delete(id)
    frame.replaceChildren(composer)
    // Or the next letters typed would be read as shortcuts. Not if the focus has
    // moved on, or the list was gone a while: that's archived and restored, where
    // a move only takes as long as the server needs to render the list.
    if (!focus || document.activeElement !== document.body || performance.now() - focus.at > 10000) return

    const list = document.getElementById(focus.list)
    if (list) list.scrollTop = list.scrollHeight - focus.fromBottom
    focus.element.focus({ preventScroll: true })
  })
}

// Being sent to another page isn't success: that's signing in again.
function added({ success, fetchResponse }) {
  return success && !fetchResponse.redirected
}

export default class extends Controller {
  static targets = ["form", "input", "closed", "open", "createKey", "error"]

  initialize() {
    this.submitting = false
    this.onOutsideClick = this.onOutsideClick.bind(this)
    this.onSubmittedWhileAway = this.onSubmittedWhileAway.bind(this)
  }

  connect() {
    this.frame = this.element.closest("turbo-frame")
    this.board = this.element.closest("#board_lists")
    document.addEventListener("mousedown", this.onOutsideClick, true)
    document.removeEventListener("turbo:submit-end", this.onSubmittedWhileAway)

    // Only when it opens, not each time its list is moved or re-rendered.
    if (this.opened) return
    this.opened = true
    this.inputTarget.focus()
    this.element.scrollIntoView({ block: "nearest" })
  }

  disconnect() {
    document.removeEventListener("mousedown", this.onOutsideClick, true)

    // Its frame went too, so it wasn't closed or replaced by a fresh one.
    if (this.frame && !this.frame.isConnected && this.board?.isConnected) {
      carried.set(this.frame.id, {
        composer: this.element, board: this.board, focus: focus?.composer === this.element ? focus : null
      })
      // Off the page, its form can't be told that the card was saved.
      document.addEventListener("turbo:submit-end", this.onSubmittedWhileAway)
      putCarriedBack()
    }
  }

  // The answer has nowhere to put a fresh composer either, so this one is
  // emptied, key and all: the same title again would be another card.
  onSubmittedWhileAway(event) {
    if (event.detail.formSubmission.formElement !== this.formTarget) return

    this.submitted(event)
    if (!added(event.detail)) return

    this.inputTarget.value = ""
    this.openTarget.value = ""
    delete this.element.dataset.createKey
  }

  enter(event) {
    if (event.isComposing) return

    event.preventDefault()
    if (this.submitting) return
    if (this.blank) return this.close()

    this.openTarget.value = event.shiftKey ? "1" : ""
    this.formTarget.requestSubmit()
  }

  // Covers the Add card button as well as Enter.
  guard(event) {
    if (this.blank || this.submitting) {
      event.preventDefault()
      this.inputTarget.focus()
      return
    }

    this.submitting = true
    this.errorTarget.hidden = true
    this.createKeyTarget.value = createKeyFor(this.element, this.inputTarget.value.trim())
  }

  // Turbo would put an error page, or the sign-in page, in the box's place:
  // "Content missing", and the title gone.
  keepIfNotAdded(event) {
    const { fetchResponse } = event.detail
    if (!added({ success: fetchResponse.succeeded, fetchResponse })) event.preventDefault()
  }

  submitted(event) {
    this.submitting = false
    if (added(event.detail)) return

    this.openTarget.value = "" // it may be tried again without Shift
    this.errorTarget.hidden = false
    // After a click on Add card the focus is on that button, or nowhere, as it's
    // disabled while sending: the next letters typed would be read as shortcuts.
    const { submitter } = event.detail.formSubmission
    if ([document.body, submitter].includes(document.activeElement)) this.inputTarget.focus({ preventScroll: true })
    this.element.scrollIntoView({ block: "nearest" })
  }

  close(event) {
    event?.preventDefault()

    const frame = this.element.closest("turbo-frame")
    if (!frame) return

    frame.replaceChildren(this.closedTarget.content.cloneNode(true))
  }

  onOutsideClick(event) {
    if (this.element.contains(event.target)) return
    // These turn up uninvited, so answering them isn't leaving: the connection
    // notice, and a message such as why this card couldn't be added.
    if (event.target.closest("[data-controller~='connection-status'], #flash")) return

    this.close()
  }

  get blank() {
    return this.inputTarget.value.trim() === ""
  }
}
