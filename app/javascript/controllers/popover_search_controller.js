import { Controller } from "@hotwired/stimulus"

// The search field at the top of Trello's Labels and Members popovers: hides
// the rows whose text doesn't contain what's typed. Rows are marked with
// data-popover-search-text (rows replaced by a turbo stream carry the
// attribute again, and the filter is re-applied on the next keystroke).
export default class extends Controller {
  static targets = ["input"]

  filter() {
    const query = this.inputTarget.value.trim().toLowerCase()
    this.element.querySelectorAll("[data-popover-search-text]").forEach((row) => {
      row.classList.toggle("hidden", query !== "" && !row.dataset.popoverSearchText.toLowerCase().includes(query))
    })
  }
}
