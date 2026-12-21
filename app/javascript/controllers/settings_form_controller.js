import { Controller } from "@hotwired/stimulus"

// Trello's Settings page saves on every change: there is no Save button.
// Wraps account/settings' one form (notifications + accessibility).
//
// - save: any box changed → submit the whole form. update_settings writes
//   every field from what's submitted, so the form always goes as one.
// - toggleAll: Trello's "Select all" sets every notification box, then saves.
//   It reflects the boxes in turn: checked when all are on, mixed
//   (indeterminate) when only some are.
export default class extends Controller {
  static targets = ["all", "item"]

  connect() {
    this.syncAll()
  }

  save(event) {
    // The colorblind switch also takes effect on this page straight away;
    // other pages pick it up from <html data-colorblind> on render.
    if (event?.target?.name === "user[colorblind]") {
      document.documentElement.toggleAttribute("data-colorblind", event.target.checked)
    }
    this.syncAll()
    this.element.requestSubmit()
  }

  toggleAll() {
    const on = this.allTarget.checked
    this.itemTargets.forEach((box) => { box.checked = on })
    this.save()
  }

  syncAll() {
    if (!this.hasAllTarget) return
    const checked = this.itemTargets.filter((box) => box.checked).length
    this.allTarget.checked = checked === this.itemTargets.length
    this.allTarget.indeterminate = checked > 0 && checked < this.itemTargets.length
  }
}
