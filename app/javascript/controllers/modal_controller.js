import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog"]

  connect() {
    // Close when clicking the dark background
    this.element.addEventListener("click", (e) => {
      if (e.target === this.element) {
        this.close()
      }
    })

    // The frame element itself is only ever connected once (it lives in
    // the layout permanently); its content — including the dialog target —
    // is swapped in fresh each time a card opens. Move focus into the
    // dialog on every load rather than in connect(), which won't refire.
    this.element.addEventListener("turbo:frame-load", (event) => {
      // ONLY this frame's own load. turbo:frame-load BUBBLES, so every nested
      // frame inside the modal (the inline title editor, the description
      // editor, the due pill, the label rows) also reaches this listener — and
      // pulling focus onto the dialog after one of those loads is actively
      // destructive: the inline title editor autofocuses its field, so the
      // steal fired blur, and blur saves, closing the editor before a single
      // keystroke landed. The other nested frames had the same theft, just
      // without a blur handler to make it visible.
      if (event.target !== this.element) return

      if (this.hasDialogTarget) this.dialogTarget.focus()
      this.openRequestedPicker()
    })

    if ("openAgain" in this.element.dataset) this.openAgain()
  }

  // Back, to the copy Turbo made of a card's own page (see close). If the card
  // can't be opened any more, what the server says instead is shown as a page,
  // where Turbo would put "Content missing" under the board: that it isn't
  // there, or signing in.
  openAgain() {
    delete this.element.dataset.openAgain
    this.element.addEventListener("turbo:frame-missing", (event) => {
      if (event.target !== this.element) return

      event.preventDefault()
      event.detail.visit(event.detail.response.url, { action: "replace" })
    })
    this.element.src = document.body.dataset.openedCard
  }

  // The quick card editor links here with ?picker=…: open that popover, as
  // Trello's quick editor buttons do.
  openRequestedPicker() {
    const picker = this.hasDialogTarget && this.dialogTarget.dataset.openPicker
    if (picker) this.openPicker(picker)
  }

  // A button inside the card (the template banner's "Create card from
  // template") opening one of the same popovers.
  pick(event) {
    event.preventDefault()
    event.stopPropagation() // or the window click that hides dropdowns closes it again
    this.openPicker(event.params.picker)
  }

  openPicker(picker) {
    const dialog = this.dialogTarget
    const click = (selector) => dialog.querySelector(selector)?.click()
    requestAnimationFrame(() => {
      switch (picker) {
        case "labels":  return click('button[aria-label="Add labels"]')
        case "members": return click('button[aria-label="Add members"]')
        case "dates":   return click('button[aria-label="Set due date"]')
        case "cover":
          return [...dialog.querySelectorAll("#quick_add_row button")].find((b) => b.textContent.trim() === "Cover")?.click()
        case "move":    return click('button[aria-label^="Move card"]')
        case "copy":
          click('button[aria-label="Card actions"]')
          return [...dialog.querySelectorAll("#card_actions_menu button")].find((b) => b.textContent.includes("Copy Card"))?.click()
      }
    })
  }

  close(event) {
    if (event?.type === "turbo:before-render") {
      if (this.alreadyIn(event.detail.newBody)) return

      // Turbo is about to copy the page for Back, with this frame emptied. The
      // layout says when the page is a card's own.
      if (document.body.dataset.openedCard && this.showsCard) this.element.dataset.openAgain = ""
    }

    // Remove the src attribute to empty the frame
    this.element.removeAttribute("src")
    this.element.innerHTML = ""
  }

  // After a redirect, Turbo says twice that it's about to draw the page. By the
  // second time it's drawn, and what the page opened with (the layout gives this
  // frame a src) is what would be closed. Compared in full, as Turbo makes a
  // frame's src a full address once it has loaded.
  alreadyIn(newBody) {
    const [incoming, current] = [newBody.querySelector(`#${this.element.id}`), this.element].map((frame) => {
      const src = frame?.getAttribute("src")
      return src && new URL(src, document.baseURI).href
    })
    return !!incoming && incoming === current
  }

  // Not Share or Switch boards, which open here too. Saving something in a card
  // draws the frame again without its src. It may be another card than the page
  // was opened with (the arrow keys): Turbo still keeps the page under the first.
  get showsCard() {
    const src = this.element.getAttribute("src")
    return src ? new URL(src, document.baseURI).pathname.startsWith("/cards/") : this.hasDialogTarget
  }
}
