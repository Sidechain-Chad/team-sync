import { Controller } from "@hotwired/stimulus"

// Trello's Pin list (List actions > Pin list): pinned lists sit at the front
// of the board, in the order they were pinned, and stay put while the other
// lists scroll sideways under them. The pin icon in a pinned list's header
// unpins it. Trello keeps this in the browser (localStorage), not on the
// board, so it's the viewer's own layout: nobody else's board changes, and
// the list's saved position doesn't either.
//
// Pinned lists keep their place in the DOM. CSS `order` shows them first and
// `position: sticky` (application.css, [data-pinned]) holds them there.
// SortableJS counts a drop position from DOM order (event.newIndex counts
// every sibling), so dragging the other lists still sends the right
// position. list_sort_controller leaves pinned lists out of its draggables,
// so a pinned list can't be dragged or used as a drop target.
//
// The other columns are clipped at the divider as they scroll under the
// pinned ones, as in Trello; otherwise a short pinned list leaves the cards
// of a taller list showing beneath it, left of the divider.
//
// Re-applied when a list is added or replaced (broadcasts replace whole list
// columns) and whenever a pinned list changes width (collapse/expand).
export default class extends Controller {
  static values = { boardId: String }

  connect() {
    this.clip = this.clip.bind(this)
    this.element.addEventListener("scroll", this.clip, { passive: true })
    window.addEventListener("resize", this.clip)
    this.resizeObserver = new ResizeObserver(() => this.position())
    this.mutationObserver = new MutationObserver(() => this.apply())
    this.mutationObserver.observe(this.element, { childList: true })
    this.apply()
  }

  disconnect() {
    this.element.removeEventListener("scroll", this.clip)
    window.removeEventListener("resize", this.clip)
    this.mutationObserver.disconnect()
    this.resizeObserver.disconnect()
  }

  toggle(event) {
    const id = String(event.params.id)
    const onBoard = new Set(this.lists.map(list => list.dataset.id))
    // Drop ids of lists that have since left the board.
    const ids = this.ids.filter(pinned => onBoard.has(pinned))
    const at = ids.indexOf(id)
    if (at === -1) ids.push(id)
    else ids.splice(at, 1)

    if (ids.length) localStorage.setItem(this.key, JSON.stringify(ids))
    else localStorage.removeItem(this.key)
    this.apply()
  }

  apply() {
    const ids = this.ids
    this.resizeObserver.disconnect()

    this.lists.forEach(list => {
      const at = ids.indexOf(list.dataset.id)
      if (at === -1) {
        list.removeAttribute("data-pinned")
        list.removeAttribute("data-pinned-last")
        list.style.removeProperty("order")
        list.style.removeProperty("left")
        list.style.removeProperty("clip-path")
      } else {
        list.setAttribute("data-pinned", "")
        list.style.order = String(at - ids.length)
        this.resizeObserver.observe(list)
      }
    })
    this.position()
  }

  // Each pinned list sticks just right of the ones pinned before it.
  position() {
    const pinned = this.lists
      .filter(list => list.hasAttribute("data-pinned"))
      .sort((a, b) => Number(a.style.order) - Number(b.style.order))
    // Sticky offsets are measured from inside the container's padding, so
    // the first pinned list sits at 0 (the board's px-4 already applies).
    let left = 0

    pinned.forEach((list, i) => {
      const gap = parseFloat(getComputedStyle(list).marginRight) || 0
      list.style.left = `${left}px`
      list.style.setProperty("--pinned-gap", `${gap}px`)
      list.toggleAttribute("data-pinned-last", i === pinned.length - 1)
      if (list.offsetParent) left += list.offsetWidth + gap
    })
    this.clip()
  }

  // Cut every other column (lists, the add-list column, Archived items) at
  // the divider. Only the left edge is inset; the other sides are pushed far
  // out so an open ⋯ menu that overflows its list is never cut off.
  clip() {
    const last = this.element.querySelector(":scope > [data-pinned-last]")
    const others = Array.from(this.element.children).filter(child => !child.hasAttribute("data-pinned"))
    const edge = last && last.offsetParent
      ? last.getBoundingClientRect().right + (parseFloat(last.style.getPropertyValue("--pinned-gap")) || 0) / 2
      : null

    others.forEach(column => {
      const cut = edge === null ? 0 : edge - column.getBoundingClientRect().left
      if (cut > 0) column.style.clipPath = `inset(-100vh -100vw -100vh ${cut}px)`
      else column.style.removeProperty("clip-path")
    })
  }

  get lists() {
    return Array.from(this.element.children).filter(child => child.dataset.id)
  }

  get ids() {
    try {
      const ids = JSON.parse(localStorage.getItem(this.key))
      return Array.isArray(ids) ? ids.map(String) : []
    } catch {
      return []
    }
  }

  get key() {
    return `teamsync:pinned-lists:${this.boardIdValue}`
  }
}
