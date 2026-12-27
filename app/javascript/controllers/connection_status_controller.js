import { Controller } from "@hotwired/stimulus"

// Says when the connection drops while a page is open, and when it returns.
// (Opening a page with no connection is the service worker's job: see
// public/service-worker.js.)
//
// It offers a reload rather than doing one, because a half-written comment
// would be lost. Reloading matters: Action Cable reconnects by itself, but
// doesn't resend what it broadcast in the meantime.
export default class extends Controller {
  static targets = ["offline", "online"]

  // Also runs when Turbo restores a cached page, whose notice may be out of date.
  connect() {
    this.refresh()
  }

  // On pageshow too: the Back button can bring back a page the browser kept
  // whole, which never heard the connection change while it was away.
  refresh() {
    this.show(navigator.onLine ? null : this.offlineTarget)
  }

  offline() {
    this.show(this.offlineTarget)
  }

  online() {
    this.show(this.onlineTarget)
  }

  dismiss() {
    this.show(null)
  }

  reload() {
    window.location.reload()
  }

  show(notice) {
    this.offlineTarget.hidden = notice !== this.offlineTarget
    this.onlineTarget.hidden = notice !== this.onlineTarget
  }
}
