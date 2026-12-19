import { Controller } from "@hotwired/stimulus"

// The label form's preview pill follows the title and colour as you edit
// them, like Trello's Create/Edit label popover. Colour classes come from the
// server (label_solid_class) on each swatch, so no palette lives in JS.
export default class extends Controller {
  static targets = ["preview", "name"]

  update() {
    const checked = this.element.querySelector("input[type=radio][name$='[color]']:checked")
    const preview = this.previewTarget

    if (checked) {
      preview.classList.remove(...preview.dataset.labelPreviewClasses.split(" ").filter(Boolean))
      preview.classList.add(...checked.dataset.labelPreviewClasses.split(" ").filter(Boolean))
      preview.dataset.labelPreviewClasses = checked.dataset.labelPreviewClasses
    }

    preview.textContent = this.nameTarget.value.trim() || checked?.dataset.colorName || ""
  }
}
