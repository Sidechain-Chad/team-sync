import { Controller } from "@hotwired/stimulus"

// Trello's Reply under a comment: starts a comment mentioning its author in
// the card's comment box (the mention notifies them when posted).
export default class extends Controller {
  reply(event) {
    const box = document.querySelector('#new_comment_form textarea[name="comment[content]"]')
    if (!box) return

    const mention = `@${event.params.name} `
    if (!box.value.startsWith(mention)) box.value = mention + box.value
    box.dispatchEvent(new Event("input", { bubbles: true }))
    box.focus()
    box.setSelectionRange(box.value.length, box.value.length)
  }
}
