import { Controller } from "@hotwired/stimulus"

// Rendered once by cards/create.turbo_stream.erb after a Shift+Enter create:
// opens the new card exactly as clicking its tile would (a link into the
// modal frame that advances history to the card's URL), then removes itself.
export default class extends Controller {
  static values = { url: String }

  connect() {
    const link = document.createElement("a")
    link.href = this.urlValue
    link.dataset.turboFrame = "modal"
    link.dataset.turboAction = "advance"
    link.hidden = true
    document.body.appendChild(link)
    link.click()
    link.remove()
    this.element.remove()
  }
}
