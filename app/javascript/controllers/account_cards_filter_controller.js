import { Controller } from "@hotwired/stimulus"

// Trello's "Filter cards" on the account Cards page: keyword, card status,
// due date, board and recent activity. Client-side over the rendered rows
// (data-account-filter-row); OR within a group, AND across groups. Rows
// replaced by a stream (toggling complete) are re-filtered.
const DAY = 24 * 60 * 60 * 1000

export default class extends Controller {
  static targets = ["keyword", "checkbox", "board", "clear", "badge", "empty"]

  connect() {
    this.reapply = () => requestAnimationFrame(() => this.apply())
    document.addEventListener("turbo:before-stream-render", this.reapply)
    this.apply()
  }

  disconnect() {
    document.removeEventListener("turbo:before-stream-render", this.reapply)
  }

  clear() {
    this.keywordTarget.value = ""
    this.checkboxTargets.forEach((box) => (box.checked = false))
    this.boardTarget.value = ""
    this.apply()
  }

  apply() {
    const keyword = this.keywordTarget.value.trim().toLowerCase()
    const picked = (group) => this.checkboxTargets.filter((b) => b.checked && b.dataset.group === group).map((b) => b.value)
    const status = picked("status"), due = picked("due"), activity = picked("activity")
    const board = this.boardTarget.value
    const any = keyword || status.length || due.length || activity.length || board

    const now = Date.now()
    let shown = 0
    document.querySelectorAll("[data-account-filter-row]").forEach((row) => {
      const dueAt = row.dataset.due ? Date.parse(row.dataset.due) : null
      const updatedAt = Date.parse(row.dataset.updated)
      const complete = row.dataset.completed === "true"

      const keep =
        (!keyword || row.dataset.title.includes(keyword)) &&
        (!status.length || status.includes(complete ? "complete" : "incomplete")) &&
        (!due.length || due.some((bucket) => this.dueMatches(bucket, dueAt, complete, now))) &&
        (!board || row.dataset.board === board) &&
        (!activity.length || activity.some((span) => now - updatedAt <= { day: 1, week: 7, month: 30, year: 365 }[span] * DAY))

      // Inline display, not the `hidden` class: the row's own `grid` class
      // would win over `hidden` in the generated CSS.
      row.style.display = keep ? "" : "none"
      if (keep) shown++
    })

    this.clearTarget.disabled = !any
    this.badgeTarget.classList.toggle("hidden", !any)
    if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", shown > 0)
  }

  // Overdue leaves out cards that are done, as the board filter, the due pill
  // and due:overdue in search do.
  dueMatches(bucket, dueAt, complete, now) {
    if (bucket === "none") return dueAt === null
    if (dueAt === null) return false
    if (bucket === "overdue") return dueAt < now && !complete
    const span = { day: 1, week: 7, month: 30 }[bucket]
    return dueAt >= now && dueAt - now <= span * DAY
  }
}
