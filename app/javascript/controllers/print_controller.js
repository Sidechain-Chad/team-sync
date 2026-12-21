import { Controller } from "@hotwired/stimulus"

// Trello's board menu > Print: the browser's print dialog, after the menu has
// closed (the print styles in application.css lay the board out for paper).
export default class extends Controller {
  print() {
    setTimeout(() => window.print(), 50)
  }
}
