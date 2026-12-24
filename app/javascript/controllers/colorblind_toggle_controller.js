import { Controller } from "@hotwired/stimulus"
import { patch } from "@rails/request.js"

// Trello's "Enable colorblind friendly mode" button in the board menu's Labels
// panel. Applies the change to this page straight away (<html data-colorblind>,
// which the label patterns in application.css hang off), saves it
// (account#update_colorblind, which renders nothing) and flips its own label.
export default class extends Controller {
  async apply(event) {
    event.preventDefault()
    const on = !document.documentElement.hasAttribute("data-colorblind")
    document.documentElement.toggleAttribute("data-colorblind", on)

    const button = this.element.querySelector("button")
    if (button) button.textContent = on ? "Disable colorblind friendly mode" : "Enable colorblind friendly mode"

    await patch(this.element.action, { body: JSON.stringify({ colorblind: on ? "1" : "0" }), contentType: "application/json" })
  }
}
