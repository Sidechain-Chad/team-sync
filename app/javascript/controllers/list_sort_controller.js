import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"
import { patch } from "@rails/request.js"
import { beforeMove, afterMove } from "unsaved_moves"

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
      onStart: (event) => beforeMove(event.item),
      onEnd: this.end.bind(this)
    })
  }

  end(event) {
    // A broadcast re-rendered or removed it mid-drag, so what was dropped is no
    // longer on the board, and its replacement is wherever it was dragged past.
    if (!event.item.isConnected) return afterMove(Promise.reject(new Error("re-rendered while being dragged")))

    const id = event.item.dataset.id
    const newPosition = event.newIndex + 1

    afterMove(patch(`/lists/${id}/move`, {
      body: JSON.stringify({
        list: { position: newPosition }
      })
    }))
  }
}
