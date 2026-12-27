// Cards and lists move on screen before the server has saved the move. When one
// isn't saved (refused, or never answered), this puts the board back as it was,
// then shows what the server really has as soon as it can be reached.
//
//   beforeMove(item)     before it moves
//   afterMove(request)   once it has moved, with the request saving that
//   afterMove()          picked up, but dropped where it was
//
// The server decides rather than working out here where each thing belongs:
// other moves may be waiting, and teammates may have changed, archived or
// deleted any of it meanwhile.

let board = null     // the #board_lists all of this is about
let before = null    // how it looked when nothing was waiting
let moved = new Set() // what has moved since
let outdated = false // `before` no longer matches what's saved
let moving = 0       // things being moved right now (a key can move one mid-drag)
let waiting = 0      // moves not answered yet
let wrong = false    // the board shows something that wasn't saved
let refreshes = 0    // so only the newest refresh counts
let changes = 0      // so it can tell the board changed while it loaded
let retry = null

export function beforeMove(item) {
  // A page left in the middle of a drag never says the drag ended.
  if (!board?.isConnected) moving = 0
  board = document.getElementById("board_lists")

  if (!before?.every(({ container }) => container.isConnected)) {
    // Taken now it would include moves still waiting to be saved.
    if (waiting) outdated = true
    before = arrangement()
  }
  moved.add(item)
  moving += 1
}

export function afterMove(request) {
  moving = Math.max(0, moving - 1)
  if (!request) return settle()

  waiting += 1
  request.then((response) => {
    if (!response.ok) throw new Error(`HTTP ${response.statusCode}`)
    outdated = true
  }).catch((error) => {
    console.error("Move not saved:", error)
    wrong = true
  }).finally(() => {
    waiting -= 1
    settle()
  })
}

window.addEventListener("online", settle)
document.addEventListener("turbo:before-stream-render", () => changes += 1)

// Waits for every move to be answered: correcting the board sooner would undo
// one that is still being saved, or take a card out of someone's hand.
function settle() {
  if (moving || waiting) return

  // Moving a list takes it out of the page for a moment, which would save a
  // half-typed name in it: that field saves when it loses the focus.
  if (wrong && [...moved].some((item) => typingIn(item))) return settleLater({ offline: true })

  if (wrong) {
    if (!outdated) putBack()
    showSavedBoard()
  }
  before = null
  moved = new Set()
  outdated = false
}

// Reconnecting settles by itself, so there's no point asking while offline.
function settleLater({ offline = false } = {}) {
  clearTimeout(retry)
  if (offline || navigator.onLine) retry = setTimeout(settle, 5000)
}

function arrangement() {
  return [...document.querySelectorAll("#board_lists, #board_lists [id^='list_'][id$='_cards']")]
    .map((container) => ({ container, items: itemsIn(container) }))
}

// Only while it's all still there. If a broadcast has re-rendered any of it,
// the server can be reached, so showSavedBoard sorts it out.
function putBack() {
  if (!before?.every(({ container, items }) => [container, ...items].every((el) => el.isConnected))) return

  // Only what moved: re-inserting anything else would close what's open in it
  // and take the focus from someone typing there, whose next letters would
  // then be read as shortcuts.
  const focused = document.activeElement
  before.forEach(({ container, items }) => {
    // From the end, so whatever each one goes before is already in place.
    items.toReversed().forEach((item, i, reversed) => {
      if (moved.has(item)) container.insertBefore(item, reversed[i - 1] || afterLast(container))
    })
  })
  if (focused !== document.activeElement) focused.focus({ preventScroll: true })
}

// Whatever follows the cards or lists, such as "Add a card".
function afterLast(container) {
  const last = itemsIn(container).findLast((item) => !moved.has(item))
  return last ? last.nextSibling : container.querySelector(":scope > [id$='_new_card'], :scope > #new_list_form")
}

async function showSavedBoard() {
  if (!board.isConnected) return wrong = false // another page by now
  if (inUse()) return settleLater()

  const refresh = (refreshes += 1)
  const seen = changes
  try {
    // Not location.href: an open card puts its own address there.
    const response = await fetch(`/boards/${board.dataset.pinnedListsBoardIdValue}`, { headers: { Accept: "text/html" } })
    if (response.status === 404) return wrong = false // the board is gone
    if (!response.ok) throw new Error(`HTTP ${response.status}`)

    const saved = new DOMParser().parseFromString(await response.text(), "text/html").getElementById("board_lists")
    if (refresh !== refreshes || moving || waiting) return // a newer refresh, or that move, takes over
    // Another page by now, or signed out.
    if (!board.isConnected || !saved) return wrong = false
    // Someone's change arrived after the server drew this copy, so it's too old.
    if (seen !== changes) return settle()
    if (inUse()) return settleLater()

    wrong = false
    await replaceLists(saved)
  } catch (error) {
    console.warn("Couldn't refresh the board:", error)
    settleLater()
  }
}

// As a stream, so that whatever watches those (the filter) reapplies.
async function replaceLists(saved) {
  const scrolled = [...board.querySelectorAll("[id$='_cards']")].map((list) => [list.id, list.scrollTop])
  const stream = document.createElement("turbo-stream")
  stream.setAttribute("action", "update")
  stream.setAttribute("target", board.id)
  const template = document.createElement("template")
  template.innerHTML = saved.innerHTML
  stream.append(template)
  document.body.append(stream)
  const selected = document.activeElement.closest("#board_lists turbo-frame[id^='card_']")?.id
  await stream.render()

  // Or the next shortcut would act on whichever card is under the mouse.
  if (selected && document.activeElement === document.body) {
    document.querySelector(`#${selected} [data-filter-due]`)?.focus({ preventScroll: true })
  }
  scrolled.forEach(([id, top]) => {
    const list = document.getElementById(id)
    if (list) list.scrollTop = top
  })
}

// Replacing the lists would close an open menu and lose anything typed. Typed
// is judged against the default, because some fields come filled in, and not in
// closed menus, which keep what was last typed in them.
function inUse() {
  if (board.querySelector("[aria-expanded='true']")) return true

  return [...board.querySelectorAll("textarea, input")]
    .some((field) => field === document.activeElement || (field.value !== field.defaultValue && !field.closest(".hidden[data-dropdown-target='menu']")))
}

function typingIn(item) {
  return item !== document.activeElement && item.contains(document.activeElement) &&
    document.activeElement.matches("textarea, input")
}

// Only cards and lists: [data-id] leaves out "Add a card" and "Add another list".
function itemsIn(container) {
  return [...container.querySelectorAll(":scope > [data-id]")]
}
