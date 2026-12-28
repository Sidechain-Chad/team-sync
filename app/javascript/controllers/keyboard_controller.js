import { Controller } from "@hotwired/stimulus"
import { post, patch, destroy } from "@rails/request.js"
import { beforeMove, afterMove } from "unsaved_moves"

// Board-level keyboard shortcuts (Trello-style): a focus ring you move with
// the arrows, single-key actions on the focused card, plus global keys for
// search/filter/help. Every action dispatches by activating an EXISTING
// control (click a real link/button) rather than reimplementing behavior —
// see cards/_card.html.erb, lists/_list.html.erb, and boards/_filter_popover.
//
// Focus mechanism: real DOM focus. Each card's visible "surface" div (the
// one already carrying the focus-within:outline-brand-600 classes and the
// group-focus-within action-cluster reveal) gets tabindex="-1" in the ERB;
// navigating here just calls .focus() on that div, so the existing CSS
// paints the brand outline and reveals the hover actions for free — no new
// styles, no separate "focused card" state to keep in sync with the DOM.
//
// Trello parity (trello.com/shortcuts): card keys act on the ACTIVE card —
// the arrow-key focus if there is one, else the card under the mouse, and
// while the card modal is open, the open card. Keys for features TeamSync
// doesn't have (voting, undo/redo/repeat, clipboard copy/move, bulk select,
// the board sidebar) are deliberately absent. Writes that have no control on
// the board (assign self, watch, number-key labels, move to adjacent list)
// call the same endpoints the modal's controls use; the tile then updates by
// the usual board broadcast.
const LABEL_KEYS = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"] // Label::COLORS order
const LABELS_COLLAPSED_KEY = "teamsync:labels-collapsed"

export default class extends Controller {
  static targets = ["helpOverlay"]
  // userId: for space (assign self). labels: [{id, color}] in board order, for
  // the number keys. Both rendered by boards/show.
  // enabled: Trello's Settings > "Enable keyboard shortcuts" (User#keyboard_shortcuts).
  // readOnly: the board is closed, so the keys that would change a card do nothing.
  static values = { userId: String, labels: Array, enabled: { type: Boolean, default: true }, readOnly: Boolean }

  connect() {
    this.boundKeydown = this.keydown.bind(this)
    document.addEventListener("keydown", this.boundKeydown)

    this.hoveredCardId = null
    this.hoveredListId = null
    // A card moved by the keyboard stays the active card until the mouse
    // really moves — the broadcast that re-renders its list replaces the
    // focused tile (dropping focus), and the card is no longer under the
    // cursor either.
    this.stickyCardId = null
    this.boundClearSticky = () => { this.stickyCardId = null }
    document.addEventListener("mousemove", this.boundClearSticky)
    this.boundTrackHover = this.trackHover.bind(this)
    this.boundClearHover = () => { this.hoveredCardId = null; this.hoveredListId = null }
    this.element.addEventListener("mouseover", this.boundTrackHover)
    this.element.addEventListener("mouseleave", this.boundClearHover)

    this.element.classList.toggle("labels-collapsed", localStorage.getItem(LABELS_COLLAPSED_KEY) === "1")

    // Trello: clicking a label on a tile toggles label names (like `;`)
    // rather than opening the card. Capture phase, so the tile's link (and
    // Turbo) see a prevented click.
    this.boundLabelClick = (event) => {
      if (!event.target.closest?.("#board_lists [data-label-pill]")) return
      event.preventDefault()
      event.stopPropagation()
      this.toggleLabelNames()
    }
    this.element.addEventListener("click", this.boundLabelClick, true)

    // Trello: right-clicking a card opens its quick editor.
    this.boundContextMenu = (event) => {
      const tile = event.target.closest?.('#board_lists turbo-frame[id^="card_"]')
      const pencil = tile?.querySelector('a[aria-label="Edit card"]')
      if (!pencil) return
      event.preventDefault()
      pencil.click()
    }
    this.element.addEventListener("contextmenu", this.boundContextMenu)
  }

  disconnect() {
    document.removeEventListener("keydown", this.boundKeydown)
    this.element.removeEventListener("mouseover", this.boundTrackHover)
    this.element.removeEventListener("mouseleave", this.boundClearHover)
    document.removeEventListener("mousemove", this.boundClearSticky)
    this.element.removeEventListener("click", this.boundLabelClick, true)
    this.element.removeEventListener("contextmenu", this.boundContextMenu)
  }

  // Ids, not elements: tiles are replaced by broadcasts all the time.
  trackHover(event) {
    const frame = event.target.closest?.('turbo-frame[id^="card_"]')
    this.hoveredCardId = frame ? frame.id : null
    const list = event.target.closest?.('[id^="list_"][data-id]')
    this.hoveredListId = list ? list.dataset.id : null
  }

  keydown(event) {
    // Shortcuts switched off in Settings: every key is left alone (the
    // clipboard keys included), except Escape. Closing the card, a popover
    // or a field is how every dialog works, not a Trello shortcut.
    if (!this.enabledValue) {
      if (event.key === "Escape") this.handleEscape(event)
      return
    }

    if (this.clipboardKeydown(event)) return

    // Never hijack a modifier combo (Cmd/Ctrl/Alt) — those are the
    // browser's or OS's to handle (Cmd+F, Ctrl+N, etc.).
    if (event.metaKey || event.ctrlKey || event.altKey) return

    const typing = this.isTypingTarget(event.target)

    // Esc is the one shortcut that still applies while typing (closing the
    // help overlay / filter popover / card modal from inside a comment box
    // or the title edit is expected, not a hijack of the keystroke).
    if (event.key === "Escape") {
      this.handleEscape(event)
      return
    }

    if (typing) return // search box, comment field, title edit, tiptap description

    // A focused button or link owns Space and Enter (pressing it).
    if ((event.key === " " || event.key === "Enter") && event.target.closest?.("button, a, summary, [role='button']")) return

    // While the card modal is open, keys act on the open card (and `?`
    // doesn't stack the help overlay on top of it).
    if (this.modalOpen()) {
      this.modalKeydown(event)
      return
    }

    // `?` must keep working while help is already open (that's how you
    // close it again), so check it before the "everything else is inert
    // while help is showing" gate below.
    if (event.key === "?") {
      event.preventDefault()
      this.toggleHelp()
      return
    }

    if (this.helpOpen()) return // arrows/n/c/f/search inert while help overlay is up

    const active = this.activeCardFrame()
    if (active && this.cardKeydown(event, this.cardIdOf(active))) return

    switch (event.key) {
      case "/":
        event.preventDefault()
        this.focusSearch()
        break
      case "f":
        event.preventDefault()
        this.openFilter()
        break
      case "q":
        event.preventDefault()
        this.boardFilter()?.toggleMine()
        break
      case "x":
        event.preventDefault()
        this.boardFilter()?.clear()
        break
      case "ArrowUp":
      case "k":
        event.preventDefault()
        this.moveFocus(-1, "vertical")
        break
      case "ArrowDown":
      case "j":
        event.preventDefault()
        this.moveFocus(1, "vertical")
        break
      case "b":
        event.preventDefault()
        document.querySelector('a[href="/switch_boards"]')?.click()
        break
      case ";":
        event.preventDefault()
        this.toggleLabelNames()
        break
      case "e":
        event.preventDefault()
        this.activeCardFrame()?.querySelector('a[aria-label="Edit card"]')?.click()
        break
      case "ArrowLeft":
        event.preventDefault()
        this.moveFocus(-1, "horizontal")
        break
      case "ArrowRight":
        event.preventDefault()
        this.moveFocus(1, "horizontal")
        break
      case "Enter":
        this.openFocusedCard()
        break
      case "n":
        event.preventDefault()
        this.insertCard()
        break
    }
  }

  // ---- keys that act on one card, on the board or in its open modal ----

  // Returns true when it handled the key.
  cardKeydown(event, cardId) {
    const key = event.key
    if (this.readOnlyValue && key !== "s") return false // watching only affects you

    if (LABEL_KEYS.includes(key)) {
      event.preventDefault()
      this.toggleLabel(cardId, LABEL_KEYS.indexOf(key))
      return true
    }

    switch (key) {
      case "c":
        event.preventDefault()
        this.archiveCard(cardId)
        return true
      case " ":
        event.preventDefault()
        this.toggleSelf(cardId)
        return true
      case "s":
        event.preventDefault()
        patch(`/cards/${cardId}/toggle_watch`, { responseKind: "turbo-stream" })
        return true
      case "l":
        event.preventDefault()
        this.openPicker(cardId, "Add labels")
        return true
      case "m":
        event.preventDefault()
        this.openPicker(cardId, "Add members")
        return true
      case "d":
        event.preventDefault()
        this.openPicker(cardId, "Set due date")
        return true
      case ",":
      case ".":
      case "<":
      case ">":
        event.preventDefault()
        this.moveToAdjacentList(cardId, key === "," || key === "<" ? -1 : 1, key === "<" || key === ">")
        return true
    }

    return false
  }

  modalKeydown(event) {
    const cardId = this.modalCardId()
    if (!cardId) return
    if (this.cardKeydown(event, cardId)) return

    switch (event.key) {
      // Trello's "navigate card backs": open the neighbouring card in the list.
      case "ArrowRight":
      case "j":
        event.preventDefault()
        this.openNeighbour(cardId, 1)
        break
      case "ArrowLeft":
      case "k":
        event.preventDefault()
        this.openNeighbour(cardId, -1)
        break
      case "t":
        event.preventDefault()
        document.querySelector(`#modal_title_card_${cardId} a`)?.click()
        break
      case "-":
        event.preventDefault()
        this.modalPickerButton("Checklist")?.click()
        break
    }
  }

  // ---- card clipboard (trello.com/shortcuts) ----
  //
  // Ctrl/Cmd+C or X over a card remembers it; Ctrl/Cmd+V over a list copies or moves it to the bottom of
  // that list. Ordinary text copy/paste is untouched: these only apply when
  // nothing is being typed and no text is selected. Same board only, as with
  // every other card move here (a list on another board is refused server-side).
  clipboardKeydown(event) {
    if (!(event.ctrlKey || event.metaKey) || event.altKey || event.shiftKey) return false
    const key = event.key.toLowerCase()
    if (!["c", "x", "v"].includes(key) || this.readOnlyValue) return false
    if (this.isTypingTarget(event.target) || this.modalOpen()) return false
    if (window.getSelection()?.toString()) return false

    if (key === "c" || key === "x") {
      const card = this.activeCardFrame()
      if (!card) return false
      // Remembered in the page only: the system clipboard is left alone.
      this.cardClipboard = { id: this.cardIdOf(card), mode: key === "x" ? "move" : "copy" }
      event.preventDefault()
      return true
    }

    // v
    const clip = this.cardClipboard
    const list = this.hoveredListId && document.getElementById(`list_${this.hoveredListId}_cards`)
    if (!clip || !list) return false
    event.preventDefault()

    if (clip.mode === "copy") {
      const title = this.tileFor(clip.id)?.querySelector("h4")?.textContent.trim()
      post(`/cards/${clip.id}/copy`, {
        body: { list_id: list.dataset.listId, title, quiet: true }, responseKind: "turbo-stream"
      })
    } else {
      this.moveToList(clip.id, list, false)
      this.cardClipboard = null
    }
    return true
  }

  // ---- the active card ----

  activeCardFrame() {
    const sticky = this.stickyCardId && document.getElementById(this.stickyCardId)
    const hovered = this.hoveredCardId && document.getElementById(this.hoveredCardId)
    return this.focusedCardFrame() ||
      (sticky && this.element.contains(sticky) ? sticky : null) ||
      (hovered && this.element.contains(hovered) ? hovered : null)
  }

  cardIdOf(frame) {
    return frame.id.replace("card_", "")
  }

  tileFor(cardId) {
    return document.getElementById(`card_${cardId}`)
  }

  // Only a CARD modal has a card: other dialogs in the modal frame (Share
  // board) are labelled differently and must not get card shortcuts.
  modalCardId() {
    const dialog = this.modalFrame()?.querySelector('[data-modal-target="dialog"]')
    const label = dialog?.getAttribute("aria-labelledby") || ""
    return label.startsWith("card_modal_title_") ? label.replace("card_modal_title_", "") : null
  }

  // ---- card actions ----

  archiveCard(cardId) {
    if (this.modalCardId() === cardId) {
      const form = this.modalFrame().querySelector(`form[action="/cards/${cardId}/archive"]`)
      if (form) return form.requestSubmit()
    }
    this.tileFor(cardId)?.querySelector('[data-role="keyboard-archive"]')?.click()
  }

  toggleSelf(cardId) {
    const tile = this.tileFor(cardId)
    if (!tile || !this.userIdValue) return

    const surface = this.cardSurface(tile)
    this.toggleSaved(surface, "filterMembers", this.userIdValue,
      () => post(`/cards/${cardId}/members`, { body: { user_id: this.userIdValue }, responseKind: "turbo-stream" }),
      () => destroy(`/cards/${cardId}/members/${this.userIdValue}`, { responseKind: "turbo-stream" }))
  }

  // Flips `token` in a space-separated data attribute on the tile right away
  // and returns whether it is now present, so a second keypress before the
  // board broadcast lands toggles back rather than repeating the first write.
  // The broadcast re-renders the tile with the server's state anyway.
  toggleToken(surface, key, token) {
    const tokens = (surface?.dataset[key] || "").split(" ").filter(Boolean)
    const present = tokens.includes(token)
    const next = present ? tokens.filter((t) => t !== token) : [...tokens, token]
    if (surface) surface.dataset[key] = next.join(" ")
    return !present
  }

  // Flips it and saves it. Presses can overlap, be answered in any order, and
  // fail, so once all are answered it's left as the newest one saved made it.
  async toggleSaved(surface, key, token, add, remove) {
    const on = this.toggleToken(surface, key, token)
    this.saves ||= new WeakMap()
    if (!this.saves.has(surface)) this.saves.set(surface, {})
    const saves = this.saves.get(surface)[`${key} ${token}`] ||= { on: !on, shown: on, press: 0, presses: 0, waiting: 0 }

    const press = ++saves.presses
    saves.shown = on
    saves.waiting++
    const saved = await (on ? add() : remove()).then((response) => response.ok, () => false)
    if (saved && press > saves.press) Object.assign(saves, { on, press })

    if (--saves.waiting > 0) return
    delete this.saves.get(surface)[`${key} ${token}`]
    if (saves.shown !== saves.on) this.toggleToken(surface, key, token)
  }

  toggleLabel(cardId, colorIndex) {
    const color = ["green", "yellow", "orange", "red", "purple", "blue", "sky", "lime", "pink", "black"][colorIndex]
    const label = this.labelsValue.find((l) => l.color === color)
    const tile = this.tileFor(cardId)
    if (!label || !tile) return

    this.toggleSaved(this.cardSurface(tile), "filterLabels", String(label.id),
      () => post(`/cards/${cardId}/labels`, { body: { label_id: label.id }, responseKind: "turbo-stream" }),
      () => destroy(`/cards/${cardId}/labels/${label.id}`, { responseKind: "turbo-stream" }))
  }

  // Trello opens these pickers over the card. Here the picker lives in the
  // card modal, so open the card first if it isn't already.
  openPicker(cardId, label) {
    if (this.modalCardId() === cardId) {
      this.modalPickerButton(label)?.click()
      return
    }

    const frame = this.modalFrame()
    const onLoad = (event) => {
      if (event.target !== frame) return
      frame.removeEventListener("turbo:frame-load", onLoad)
      // After modal_controller has moved focus into the dialog.
      requestAnimationFrame(() => this.modalPickerButton(label)?.click())
    }
    frame?.addEventListener("turbo:frame-load", onLoad)
    this.tileFor(cardId)?.querySelector('a[data-turbo-frame="modal"]')?.click()
  }

  modalPickerButton(label) {
    const frame = this.modalFrame()
    if (!frame) return null
    return frame.querySelector(`button[aria-label="${label}"]`) ||
      [...frame.querySelectorAll("#quick_add_row button")].find((b) => b.textContent.trim() === label) ||
      null
  }

  // , and . move to the BOTTOM of the adjacent list; < and > to the TOP.
  // Counted from the card's own list even when that list is collapsed (a
  // card open from its link or a notification), skipping collapsed lists.
  moveToAdjacentList(cardId, delta, toTop) {
    const tile = this.tileFor(cardId)
    const target = this.nextShownList(tile?.closest("[data-list-id]"), delta)
    if (!tile || !target) return
    this.moveToList(cardId, target, toTop)
  }

  // The first shown (not collapsed) list after `from` on screen, in the
  // direction of delta. `from` itself may be collapsed.
  nextShownList(from, delta) {
    const lists = this.orderedLists()
    const start = lists.indexOf(from)
    if (start === -1) return null
    for (let i = start + delta; i >= 0 && i < lists.length; i += delta) {
      if (this.isShown(lists[i])) return lists[i]
    }
    return null
  }

  // Moves a tile into a list's card container, top or bottom, the way a drag
  // does, then tells the server.
  moveToList(cardId, target, toTop) {
    const tile = this.tileFor(cardId)
    if (!tile || !target) return

    const cards = target.querySelectorAll('turbo-frame[id^="card_"]')
    const position = toTop ? 1 : cards.length + 1

    // Move the tile now, the way SortableJS does for a drag: the server
    // answers head :ok and the board broadcast re-renders both lists to its
    // canonical order. Moving it here also means a second `.` continues from
    // the new list instead of the old one.
    beforeMove(tile)
    const before = toTop ? cards[0] : target.querySelector('turbo-frame[id$="_new_card"]')
    target.insertBefore(tile, before || null)
    // The card has left the mouse, so hover no longer points at it: select it
    // with the focus ring instead, so the next key still acts on this card.
    this.focusCard(tile)
    this.stickyCardId = tile.id
    tile.scrollIntoView({ block: "nearest", inline: "nearest" })

    afterMove(patch(`/cards/${cardId}/move`, {
      body: JSON.stringify({ card: { list_id: target.dataset.listId, position } }),
      contentType: "application/json"
    }))
  }

  openNeighbour(cardId, delta) {
    const tile = this.tileFor(cardId)
    const list = tile?.closest("[data-list-id]")
    if (!list) return

    const cards = this.visibleCardsIn(list)
    const neighbour = cards[cards.indexOf(tile) + delta]
    neighbour?.querySelector('a[data-turbo-frame="modal"]')?.click()
  }

  // n: Trello opens a composer straight after the selected card (or at the
  // bottom of a hovered empty list).
  insertCard() {
    const frame = this.activeCardFrame()
    const list = frame?.closest("[data-list-id]") ||
      (this.hoveredListId && document.getElementById(`list_${this.hoveredListId}_cards`))
    if (!list) return

    const next = frame && this.visibleCardsIn(list)[this.visibleCardsIn(list).indexOf(frame) + 1]
    const inserter = next && this.application.getControllerForElementAndIdentifier(list, "gap-insert")
    if (inserter) {
      inserter.openComposer({ belowId: next.dataset.id, belowPosition: next.dataset.position, refEl: next })
    } else {
      list.querySelector('turbo-frame[id$="_new_card"] a')?.click()
    }
  }

  // ; — Trello's "toggle label names". Remembered per browser.
  toggleLabelNames() {
    const collapsed = this.element.classList.toggle("labels-collapsed")
    localStorage.setItem(LABELS_COLLAPSED_KEY, collapsed ? "1" : "0")
  }

  // ---- typing guard ----

  isTypingTarget(target) {
    if (!target || typeof target.closest !== "function") return false
    return !!target.closest('input, textarea, select, [contenteditable=""], [contenteditable="true"]')
  }

  // ---- Esc: close the top-most thing ----

  handleEscape(event) {
    const quickEdit = document.getElementById("quick_edit")
    if (quickEdit?.firstElementChild) {
      // Trello's quick card editor sits over everything: close it, unsaved.
      event.preventDefault()
      quickEdit.replaceChildren()
      return
    }

    if (this.helpOpen()) {
      event.preventDefault()
      this.closeHelp()
    } else if (this.filterOpen()) {
      event.preventDefault()
      this.closeFilter()
    } else if (this.closeOpenDropdown()) {
      event.preventDefault()
    } else if (this.modalOpen()) {
      event.preventDefault()

      // Trello peels one layer per Escape: while a field inside the card is
      // being edited, Escape leaves the field and the card stays open; only
      // the next Escape closes the card. Closing straight from a field used to
      // throw away a half-written comment or description without a word.
      // Fields with their own Escape meaning (title rename reverts, the
      // description editor stashes a draft) handle it first and stop the
      // event, so this is the fallback for everything else.
      if (this.isTypingTarget(event.target) && this.modalFrame()?.contains(event.target)) {
        event.target.blur()
        return
      }

      this.closeModal()
    } else if (this.panelOpen()) {
      // Trello's side panel (Archived items) closes last: a card opened from
      // it sits on top and goes first.
      event.preventDefault()
      if (this.isTypingTarget(event.target) && document.getElementById("board_panel").contains(event.target)) {
        event.target.blur()
        return
      }
      document.getElementById("board_panel").replaceChildren()
    }
  }

  panelOpen() {
    return !!document.getElementById("board_panel")?.firstElementChild
  }

  // ---- any other open popover ----

  // A dropdown closes itself on Escape only while focus is inside it
  // (dropdown_controller#escape). Some popovers lose focus while open: ticking
  // a label re-renders its row, dropping focus to <body>. Escape then reached
  // this chain and closed the whole card modal from under the open picker.
  // Close the popover instead, one layer at a time like Trello. Returns
  // whether there was one to close.
  closeOpenDropdown() {
    const menu = [...document.querySelectorAll('[data-controller~="dropdown"] [data-dropdown-target="menu"]')]
      .find((m) => !m.classList.contains("hidden"))
    if (!menu) return false

    const element = menu.closest('[data-controller~="dropdown"]')
    const dropdown = this.application.getControllerForElementAndIdentifier(element, "dropdown")
    if (!dropdown) return false

    dropdown.close()
    if (dropdown.hasTriggerTarget) dropdown.triggerTarget.focus()
    return true
  }

  // ---- help overlay (?) ----

  helpOpen() {
    return this.hasHelpOverlayTarget && !this.helpOverlayTarget.classList.contains("hidden")
  }

  toggleHelp() {
    if (this.helpOpen()) {
      this.closeHelp()
    } else {
      this.openHelp()
    }
  }

  openHelp() {
    if (!this.hasHelpOverlayTarget) return
    this.helpOverlayTarget.classList.remove("hidden")
    this.helpOverlayTarget.classList.add("flex")
  }

  closeHelp() {
    if (!this.hasHelpOverlayTarget) return
    this.helpOverlayTarget.classList.add("hidden")
    this.helpOverlayTarget.classList.remove("flex")
  }

  // Backdrop click closes, same convention as modal_controller.js — only
  // when the click landed on the backdrop itself, not the panel inside it.
  helpBackdropClick(event) {
    if (event.target === this.helpOverlayTarget) this.closeHelp()
  }

  // ---- filter popover (f) ----

  filterButton() {
    return document.querySelector('[aria-label="Filter cards"]')
  }

  filterMenu() {
    return this.filterButton()?.closest('[data-controller~="dropdown"]')?.querySelector('[data-dropdown-target="menu"]')
  }

  filterOpen() {
    const menu = this.filterMenu()
    return !!menu && !menu.classList.contains("hidden")
  }

  openFilter() {
    // The button's own click->dropdown#toggle handles open/close; since `f`
    // reuses that exact control, a second `f` naturally closes it again.
    this.filterButton()?.click()
  }

  closeFilter() {
    if (this.filterOpen()) this.filterButton()?.click()
  }

  // board_filter_controller shares this element (boards/show).
  boardFilter() {
    return this.application.getControllerForElementAndIdentifier(this.element, "board-filter")
  }

  // ---- search (/) ----

  focusSearch() {
    document.querySelector('input[aria-label="Search"]')?.focus()
  }

  // ---- card modal ----

  modalFrame() {
    return document.getElementById("modal")
  }

  modalOpen() {
    return !!this.modalFrame()?.querySelector('[data-modal-target="dialog"]')
  }

  // Clicks the modal's own invisible backdrop-overlay link (data-modal-exit
  // — see cards/show.html.erb), the same element a real backdrop click or
  // the ✕ button would activate, so this rides the exact same close path
  // (including any return-to/filter-preserving logic already wired to it).
  closeModal() {
    this.modalFrame()?.querySelector("[data-modal-exit]")?.click()
  }

  // ---- focused-card navigation ----

  focusedCardFrame() {
    return document.activeElement?.closest('turbo-frame[id^="card_"]') || null
  }

  cardSurface(frame) {
    return frame.querySelector("[data-filter-due]")
  }

  // The card containers only. Other elements carry data-list-id too (the
  // board filter's "3 of 7" count in each list header), and counting those
  // as lists made "the next list" the next header's counter.
  //
  // In on-screen order: a pinned list (pinned_lists_controller.js) is shown
  // first by CSS `order` while keeping its DOM place, so sort by each list
  // column's `order`. The sort is stable, so ties keep DOM order.
  //
  // A collapsed list (list_collapse_controller.js) hides its cards with
  // display:none, so they can't take focus or receive a card: allLists skips
  // it (isShown). orderedLists keeps it, for counting from a card whose own
  // list is collapsed (see nextShownList).
  allLists() {
    return this.orderedLists().filter(list => this.isShown(list))
  }

  orderedLists() {
    return Array.from(this.element.querySelectorAll('[id^="list_"][id$="_cards"][data-list-id]'))
      .map(list => [list, Number(getComputedStyle(list.closest("#board_lists > *") || list).order) || 0])
      .sort((a, b) => a[1] - b[1])
      .map(([list]) => list)
  }

  isShown(list) {
    return list.getClientRects().length > 0
  }

  // Cards currently visible in a list container, in DOM (visual) order —
  // filtered-out cards (board_filter_controller.js toggles "hidden" on the
  // surface div) are skipped so the ring never lands on an invisible card.
  visibleCardsIn(listEl) {
    return Array.from(listEl.querySelectorAll('turbo-frame[id^="card_"]')).filter((frame) => {
      const surface = this.cardSurface(frame)
      return !surface || !surface.classList.contains("hidden")
    })
  }

  focusCard(frame) {
    if (!frame) return
    this.cardSurface(frame)?.focus()
  }

  // Nothing focused yet — bootstrap onto the first visible card of the
  // first list, so arrows do something useful even before a card's ever
  // been clicked/tabbed to.
  focusFirstCard() {
    for (const list of this.allLists()) {
      const cards = this.visibleCardsIn(list)
      if (cards.length > 0) {
        this.focusCard(cards[0])
        return
      }
    }
  }

  moveFocus(delta, axis) {
    const current = this.activeCardFrame()
    if (!current) {
      this.focusFirstCard()
      return
    }

    const currentList = current.closest("[data-list-id]")
    if (!currentList) return

    if (axis === "vertical") {
      const cards = this.visibleCardsIn(currentList)
      const index = cards.indexOf(current)
      const target = cards[index + delta]
      if (target) this.focusCard(target)
      return
    }

    // horizontal — move to the same row-index card in an adjacent list,
    // skipping empty and collapsed lists in that direction; stop at the
    // boundary. Counted from the current list even when it's collapsed.
    const lists = this.orderedLists()
    const currentIndex = lists.indexOf(currentList)
    const rowIndex = Math.max(0, this.visibleCardsIn(currentList).indexOf(current))

    for (let i = currentIndex + delta; i >= 0 && i < lists.length; i += delta) {
      if (!this.isShown(lists[i])) continue
      const cards = this.visibleCardsIn(lists[i])
      if (cards.length > 0) {
        this.focusCard(cards[Math.min(rowIndex, cards.length - 1)])
        return
      }
    }
  }

  openFocusedCard() {
    const frame = this.activeCardFrame()
    if (!frame) return
    frame.querySelector('a[data-turbo-frame="modal"]')?.click()
  }


}
