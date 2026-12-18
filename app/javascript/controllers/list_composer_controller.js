import { Controller } from "@hotwired/stimulus"

// "Add another list" is a single input styled as a trigger while unfocused and
// as a composer while focused (boards/_new_list_form). Trello's Escape
// abandons the draft and closes the composer; here that means clear + blur.
export default class extends Controller {
  cancel(event) {
    event.preventDefault()
    this.element.value = ""
    this.element.blur()
  }
}
