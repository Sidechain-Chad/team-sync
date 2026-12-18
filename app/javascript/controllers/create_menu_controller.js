import { Controller } from "@hotwired/stimulus"

// The top bar's Create popover (Trello): a menu screen, and the Create board
// form behind it with a back arrow. Each open starts on the menu screen.
export default class extends Controller {
  static targets = ["menu", "board"]

  reset() {
    this.menuTarget.classList.remove("hidden")
    this.boardTarget.classList.add("hidden")
  }

  showBoard() {
    this.menuTarget.classList.add("hidden")
    this.boardTarget.classList.remove("hidden")
    this.boardTarget.querySelector("[data-dropdown-focus]")?.focus()
  }
}
