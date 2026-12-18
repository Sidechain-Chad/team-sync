import { Controller } from "@hotwired/stimulus"
import flatpickr from "flatpickr"

// Wraps a datetime-local-style input with Flatpickr. Lives inside the
// due-date popover's Turbo Frame, which re-renders on every save — connect/
// disconnect run on every open, so the instance must be torn down cleanly.
export default class extends Controller {
  static targets = ["input", "startInput", "calendar", "startToggle"]

  connect() {
    // Trello keeps the month calendar open in the Dates popover: render the
    // due date's calendar inline into the calendar target.
    const inline = this.hasCalendarTarget ? { inline: true, appendTo: this.calendarTarget } : {}
    this.picker = flatpickr(this.inputTarget, { ...this.pickerOptions(), ...inline })

    // Optional second field in the same popover (start date). Gets its own
    // Flatpickr instance — sharing one would fight over altInput.
    if (this.hasStartInputTarget) {
      this.startPicker = flatpickr(this.startInputTarget, this.pickerOptions())
      this.syncStartToggle()
    }
  }

  // Start date checkbox (Trello): unticked, the field is greyed out and its
  // value cleared, so saving drops the start date. The hidden original input
  // stays enabled so the empty value is actually submitted.
  toggleStart() {
    if (!this.startToggleTarget.checked) this.startPicker.clear()
    this.syncStartToggle()
    if (this.startToggleTarget.checked) this.startPicker.open()
  }

  syncStartToggle() {
    if (!this.hasStartToggleTarget || !this.startPicker) return
    const on = this.startToggleTarget.checked
    const field = this.startPicker.altInput || this.startInputTarget
    field.disabled = !on
    field.classList.toggle("opacity-50", !on)
  }

  disconnect() {
    if (this.picker) this.picker.destroy()
    if (this.startPicker) this.startPicker.destroy()
  }

  pickerOptions() {
    return {
      enableTime: true,
      time_24hr: false,
      dateFormat: "Y-m-d\\TH:i",
      altInput: true,
      altFormat: "M j, Y at h:i K",
      altInputClass: "w-full text-sm border border-line rounded px-2.5 py-2 focus:outline-none focus:ring-2 focus:ring-brand-700 cursor-pointer",
      defaultHour: 9,
      defaultMinute: 0,
      minuteIncrement: 15,
      disableMobile: true,
    }
  }

  // "Remove" clears the card's dating entirely — both dates, plus the
  // completed checkbox. Clearing only the due date would leave a start-only
  // card, which the Planner (a due-date view) wouldn't show at all.
  remove() {
    this.picker.clear()
    if (this.startPicker) this.startPicker.clear()
    const complete = this.element.querySelector("input[type=checkbox][name$='[completed]']")
    if (complete) complete.checked = false
    this.element.requestSubmit()
  }


}
