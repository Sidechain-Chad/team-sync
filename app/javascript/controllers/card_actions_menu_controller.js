import { Controller } from "@hotwired/stimulus"

// The card modal's ⋯ menu: the action list, and its Copy card and Share
// panels (Trello's Share: the card's link with a Copy button). A closed board's
// cards have no Copy panel.
export default class extends Controller {
  static targets = ["menu", "form", "share", "link", "copied"]

  showCopyForm() {
    this.showOnly(this.formTarget)
  }

  showShare() {
    this.showOnly(this.shareTarget)
    this.linkTarget.select()
  }

  // Trello's card menu Move: opens the list chip's Move card popover (the
  // same List + Position form). After this click has finished, so this menu's
  // own click-outside closes it and the chip's dropdown opens.
  openMove() {
    const trigger = this.element.closest("turbo-frame, body").querySelector("[data-move-card-trigger]")
    if (trigger) setTimeout(() => trigger.click())
  }

  showMenu() {
    this.showOnly(this.menuTarget)
  }

  copyLink() {
    navigator.clipboard?.writeText(this.linkTarget.value)
    this.linkTarget.select()
    this.copiedTarget.classList.remove("hidden")
  }

  reset() {
    const popover = this.element.querySelector('[data-dropdown-target="menu"]')
    if (!popover.classList.contains("hidden")) this.showMenu()
  }

  showOnly(panel) {
    ;[this.menuTarget, this.hasFormTarget && this.formTarget, this.hasShareTarget && this.shareTarget].filter(Boolean)
      .forEach((p) => p.classList.toggle("hidden", p !== panel))
    if (this.hasCopiedTarget) this.copiedTarget.classList.add("hidden")
  }
}
