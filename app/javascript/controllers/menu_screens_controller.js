import { Controller } from "@hotwired/stimulus"

// A popover with sub-screens (Trello's board menu > Change background): one
// screen shows at a time; each open starts on the first.
export default class extends Controller {
  static targets = ["screen"]

  reset() {
    this.showScreen(this.screenTargets[0]?.dataset.name)
  }

  show(event) {
    this.showScreen(event.params.screen)
  }

  showScreen(name) {
    this.screenTargets.forEach((screen) => screen.classList.toggle("hidden", screen.dataset.name !== name))
  }
}
