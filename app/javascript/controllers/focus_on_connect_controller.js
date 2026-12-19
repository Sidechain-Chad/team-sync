import { Controller } from "@hotwired/stimulus"

// Focuses its element the moment it is rendered. Only rendered onto a field by
// a response that means "carry on typing here" (e.g. a new checklist's
// "Add an item", or the same field after an item was added), never on a normal
// page or modal render. Turbo-stream content does not reliably honour the
// autofocus attribute, so this is the explicit version.
export default class extends Controller {
  connect() {
    this.element.focus()
  }
}
