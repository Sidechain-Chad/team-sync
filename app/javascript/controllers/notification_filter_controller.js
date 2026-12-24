import { Controller } from "@hotwired/stimulus"

// Trello's "Only show unread" switch in the notifications popover. On by
// default; the choice is remembered per browser.
const KEY = "teamsync:notifications-unread-only"

export default class extends Controller {
  static targets = ["toggle", "empty"]

  connect() {
    this.toggleTarget.checked = localStorage.getItem(KEY) !== "0"
    this.apply()
  }

  apply() {
    const unreadOnly = this.toggleTarget.checked
    localStorage.setItem(KEY, unreadOnly ? "1" : "0")

    const items = [...this.element.querySelectorAll("[data-notification-read]")]
    items.forEach((item) => item.classList.toggle("hidden", unreadOnly && item.dataset.notificationRead === "true"))

    // A card heading goes with its notifications: hidden when they all are.
    this.element.querySelectorAll("[data-notification-group]").forEach((group) => {
      const rows = [...group.querySelectorAll("[data-notification-read]")]
      group.classList.toggle("hidden", rows.every((row) => row.classList.contains("hidden")))
    })

    if (this.hasEmptyTarget) {
      const allHidden = items.length > 0 && items.every((item) => item.classList.contains("hidden"))
      this.emptyTarget.classList.toggle("hidden", !allHidden)
    }
  }
}
