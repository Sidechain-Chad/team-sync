import { Controller } from "@hotwired/stimulus"

// Client-side card filtering for the board canvas. No server round-trips,
// no persistence beyond the URL query string — state is read from and
// written to `?filter_due=...&filter_label=...&filter_member=...&filter_q=...`
// so a reload or a shared link restores the same view. Semantics with Any
// match (the default): OR within a category, AND across categories. With
// Exact match (Trello), a card needs every chosen option in each category.
// The keyword (Trello's "Keyword" field) is a case-insensitive substring
// match on the card title, ANDed with the rest either way.
const QUERY_PARAMS = { status: "filter_status", due: "filter_due", label: "filter_labels", member: "filter_members" }
const KEYWORD_PARAM = "filter_q"
const MATCH_PARAM = "filter_match"
const DAY = 24 * 60 * 60 * 1000
const DUE_WINDOWS = { day: DAY, week: 7 * DAY, month: 30 * DAY }
const emptyActive = () => ({ status: [], due: [], label: [], member: [] })

export default class extends Controller {
  static targets = ["checkbox", "keyword", "badge", "clearButton", "listCount", "match"]
  // The signed-in user, for `q` (Trello's "cards assigned to me" toggle).
  static values = { userId: String }

  connect() {
    // Turbo streams (drag persistence, label edits from the card modal,
    // broadcasts) bring in new card nodes, so re-evaluate the active filters
    // once each has rendered. Not on the next frame: Turbo renders in that same
    // frame, after us, which left the new cards unfiltered.
    this.boundReapply = (event) => {
      const render = event.detail.render
      event.detail.render = async (stream) => {
        await render(stream)
        this.apply()
      }
    }
    document.addEventListener("turbo:before-stream-render", this.boundReapply)

    // Belt-and-braces for any plain turbo-frame navigation (not a stream).
    this.boundFrameLoad = () => this.apply()
    document.addEventListener("turbo:frame-load", this.boundFrameLoad)

    // Back/forward restores a cached snapshot of this same page (checkbox
    // DOM state as it was at snapshot time, not necessarily matching the
    // now-current URL) — re-derive checkbox state from the URL on every
    // Turbo visit, including cache restorations, rather than trusting
    // whatever the snapshot happened to have checked.
    this.boundSyncFromURL = () => this.syncFromURL()
    document.addEventListener("turbo:load", this.boundSyncFromURL)

    // The card modal's exit links (Close button, backdrop overlay) live in
    // a separate "modal" turbo-frame (target="_top"), so each is a plain
    // board_path with no query string — closing a card would otherwise
    // silently drop the filter. Rewritten just-in-time, capture phase,
    // before Turbo's own click listener reads the href. Every such link is
    // tagged data-modal-exit (see cards/show.html.erb) rather than matched
    // by aria-label, so this catches every exit path, not just the ✕ button.
    this.boundPreserveFiltersOnClose = this.preserveFiltersOnClose.bind(this)
    document.addEventListener("click", this.boundPreserveFiltersOnClose, true)

    this.syncFromURL()
  }

  disconnect() {
    document.removeEventListener("turbo:before-stream-render", this.boundReapply)
    document.removeEventListener("turbo:frame-load", this.boundFrameLoad)
    document.removeEventListener("turbo:load", this.boundSyncFromURL)
    document.removeEventListener("click", this.boundPreserveFiltersOnClose, true)
  }

  clear() {
    this.checkboxTargets.forEach((checkbox) => (checkbox.checked = false))
    if (this.hasKeywordTarget) this.keywordTarget.value = ""
    if (this.hasMatchTarget) this.matchTarget.value = "any"
    this.apply()
  }

  // `q` (keyboard_controller.js): toggle the current user's member checkbox.
  toggleMine() {
    const mine = this.checkboxTargets.find(
      (checkbox) => checkbox.dataset.category === "member" && checkbox.value === this.userIdValue
    )
    if (!mine) return

    mine.checked = !mine.checked
    this.apply()
  }

  // Checks the boxes matching the current URL's filter_* params, then
  // applies. Unknown/stale values (e.g. a since-deleted label id) simply
  // never match a checkbox and are dropped silently.
  syncFromURL() {
    const params = new URLSearchParams(window.location.search)
    const wanted = emptyActive()
    Object.entries(QUERY_PARAMS).forEach(([category, param]) => {
      const raw = params.get(param)
      if (raw) wanted[category] = raw.split(" ").filter(Boolean)
    })

    this.checkboxTargets.forEach((checkbox) => {
      checkbox.checked = wanted[checkbox.dataset.category].includes(checkbox.value)
    })
    if (this.hasKeywordTarget) this.keywordTarget.value = params.get(KEYWORD_PARAM) || ""
    if (this.hasMatchTarget) this.matchTarget.value = params.get(MATCH_PARAM) === "all" ? "all" : "any"

    this.apply()
  }

  apply() {
    const active = emptyActive()
    this.checkboxTargets.forEach((checkbox) => {
      if (checkbox.checked) active[checkbox.dataset.category].push(checkbox.value)
    })

    active.keyword = this.hasKeywordTarget ? this.keywordTarget.value.trim() : ""
    active.exact = this.hasMatchTarget && this.matchTarget.value === "all"
    active.now = Date.now()

    const anyActive = Object.keys(QUERY_PARAMS).some((category) => active[category].length > 0) ||
      active.keyword !== ""

    if (this.hasBadgeTarget) this.badgeTarget.classList.toggle("hidden", !anyActive)
    if (this.hasClearButtonTarget) this.clearButtonTarget.disabled = !anyActive

    // Hidden via class toggle, never removed — SortableJS and turbo streams
    // need every card to stay in the DOM. Note: dragging while filtered can
    // produce surprising positions since hidden siblings still occupy
    // positions in the list; that matches Trello's behavior, so it's left
    // as-is rather than special-cased.
    this.element.querySelectorAll("[data-filter-due]").forEach((card) => {
      card.classList.toggle("hidden", !this.cardMatches(card, active))
    })

    this.updateListCounts(anyActive)
    this.updateURL(active)
  }

  // history.replaceState only — this never creates a history entry or
  // triggers a Turbo visit, so toggling a checkbox doesn't pollute
  // back/forward with one step per filter change.
  updateURL(active) {
    const params = new URLSearchParams(window.location.search)
    Object.entries(QUERY_PARAMS).forEach(([category, param]) => {
      if (active[category].length > 0) {
        params.set(param, active[category].join(" "))
      } else {
        params.delete(param)
      }
    })

    if (active.keyword) {
      params.set(KEYWORD_PARAM, active.keyword)
    } else {
      params.delete(KEYWORD_PARAM)
    }
    if (active.exact) {
      params.set(MATCH_PARAM, "all")
    } else {
      params.delete(MATCH_PARAM)
    }

    const query = params.toString()
    // Keep the #fragment: a comment's link ends in #comment_<id>, which
    // comment_anchor_controller reads once the card arrives in the modal.
    const url = window.location.pathname + (query ? `?${query}` : "") + window.location.hash
    history.replaceState(history.state, "", url)
  }

  // See the `boundPreserveFiltersOnClose` listener registered in connect().
  preserveFiltersOnClose(event) {
    const link = event.target.closest("[data-modal-exit]")
    if (!link) return

    const query = window.location.search
    if (!query) return

    const [path] = link.getAttribute("href").split("?")
    link.setAttribute("href", `${path}${query}`)
  }

  cardMatches(card, active) {
    const labels = card.dataset.filterLabels.split(" ").filter(Boolean)
    const members = card.dataset.filterMembers.split(" ").filter(Boolean)
    const complete = card.dataset.filterComplete === "true"
    const dueAt = card.dataset.filterDueAt ? Date.parse(card.dataset.filterDueAt) : null

    // One test per option; "none" means the card has none of that kind.
    const tests = {
      status: (value) => (value === "complete" ? complete : !complete),
      due: (value) => {
        if (value === "none") return dueAt === null
        if (dueAt === null) return false
        if (value === "overdue") return dueAt < active.now && !complete
        return dueAt >= active.now && dueAt <= active.now + DUE_WINDOWS[value]
      },
      label: (value) => (value === "none" ? labels.length === 0 : labels.includes(value)),
      member: (value) => (value === "none" ? members.length === 0 : members.includes(value)),
    }

    const categoriesMatch = Object.keys(tests).every((category) => {
      const chosen = active[category]
      if (chosen.length === 0) return true
      return active.exact ? chosen.every(tests[category]) : chosen.some(tests[category])
    })

    const keywordMatch =
      !active.keyword || (card.dataset.filterTitle || "").includes(active.keyword.toLowerCase())

    return categoriesMatch && keywordMatch
  }

  updateListCounts(anyActive) {
    this.listCountTargets.forEach((el) => {
      el.classList.toggle("hidden", !anyActive)

      // The header's plain card count (lists/_card_count) would read "3 of 7
      // 7" beside this while filtering; hide it then. A WIP-limit pill
      // (count/limit) stays, since the limit is information of its own.
      const total = document.getElementById(`list_${el.dataset.listId}_card_count`)
      if (total && !total.dataset.cardLimitState) total.classList.toggle("hidden", anyActive)
      if (!anyActive) return

      const container = document.getElementById(`list_${el.dataset.listId}_cards`)
      if (!container) return

      const cards = container.querySelectorAll("[data-filter-due]")
      const visible = Array.from(cards).filter((c) => !c.classList.contains("hidden")).length
      el.textContent = `${visible} of ${cards.length}`
    })
  }
}
