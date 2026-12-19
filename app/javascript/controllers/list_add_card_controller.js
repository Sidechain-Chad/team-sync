import { Controller } from "@hotwired/stimulus"

// "Add card" in the list actions menu (Trello's first list action): opens the
// composer above the list's first card, using the list's gap inserter, or the
// bottom composer when the list is empty.
export default class extends Controller {
  static values = { listId: String }

  open() {
    const cards = document.getElementById(`list_${this.listIdValue}_cards`)
    if (!cards) return

    const first = [...cards.querySelectorAll(":scope > [data-id]")]
      .find((card) => !card.querySelector("[data-filter-due]")?.classList.contains("hidden"))
    const inserter = first && this.application.getControllerForElementAndIdentifier(cards, "gap-insert")

    if (inserter) {
      inserter.openComposer({ belowId: first.dataset.id, belowPosition: first.dataset.position, refEl: first })
    } else {
      cards.querySelector('turbo-frame[id$="_new_card"] a')?.click()
    }
  }
}
