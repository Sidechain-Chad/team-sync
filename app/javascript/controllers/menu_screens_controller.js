import { Controller } from "@hotwired/stimulus"

// A popover with sub-screens (Trello's board menu > Change background, the
// list menu's "Are you sure?"): one screen shows at a time; each open starts
// on the first. Moving to a screen focuses its [data-menu-screens-focus]
// control if it has one; otherwise the hidden button that was clicked would
// leave focus nowhere.
export default class extends Controller {
  static targets = ["screen"]

  reset() {
    this.showScreen(this.screenTargets[0]?.dataset.name)
  }

  show(event) {
    this.showScreen(event.params.screen)
    const screen = this.screenTargets.find(target => target.dataset.name === event.params.screen)
    screen?.querySelector("[data-menu-screens-focus]")?.focus()
  }

  showScreen(name) {
    this.screenTargets.forEach((screen) => screen.classList.toggle("hidden", screen.dataset.name !== name))
  }
}
