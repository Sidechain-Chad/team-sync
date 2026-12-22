import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"
import { patch } from "@rails/request.js"

export default class extends Controller {
  connect() {
    this.sortable = Sortable.create(this.element, {
      animation: 250,
      easing: "cubic-bezier(0.2, 0, 0, 1)",
      handle: ".handle", // Only drag when clicking the header
      // List columns only, and not pinned ones (pinned_lists_controller.js):
      // a pinned list is shown first but keeps its DOM place, so it must not
      // be dragged or used as a drop target there. newIndex still counts it.
      draggable: "[data-id]:not([data-pinned])",
      direction: 'horizontal',
      forceFallback: true,
      fallbackTolerance: 3,
      // The lifted list goes on <body>, not into #board_lists, where
      // pinned_lists_controller.js would treat it as a column and clip it at
      // the divider.
      fallbackOnBody: true,
      ghostClass: "list-ghost",
      chosenClass: "list-chosen",
      dragClass: "list-dragging",
      onEnd: this.end.bind(this)
    })
  }

  end(event) {
    const id = event.item.dataset.id
    const newPosition = event.newIndex + 1

    patch(`/lists/${id}/move`, {
      body: JSON.stringify({
        list: { position: newPosition }
      })
    })
  }
}
