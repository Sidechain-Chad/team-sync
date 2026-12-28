require "application_system_test_case"

# Trello's Pin list (List actions > Pin list): the list moves to the front of
# the board and stays there while the other lists scroll sideways. A pin icon
# in its header unpins it. Like Trello, it is this browser's own view
# (localStorage), so the list's saved position never changes.
class ListPinTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @first = lists(:one)
    @first.update!(name: "Backlog")
    @middle = @board.lists.create!(name: "Doing", position: 2)
    @last   = @board.lists.create!(name: "Done", position: 3)

    sign_in_as users(:one)
    visit board_path(@board)
    page.execute_script("localStorage.removeItem('teamsync:pinned-lists:#{@board.id}')")
    visit board_path(@board)
  end

  test "pin a list: it moves to the front, survives a reload, and unpins from its header" do
    pin(@last)

    assert_selector "#list_#{@last.id}[data-pinned]"
    assert_operator left_of(@last), :<, left_of(@first)
    assert_equal 3, @last.reload.position, "pinning is a view setting, not a move"

    visit board_path(@board)
    assert_selector "#list_#{@last.id}[data-pinned]"
    assert_operator left_of(@last), :<, left_of(@first)

    within("#header_list_#{@last.id}") do
      find("button[aria-label='List actions']").click
      assert_selector "button", text: "Unpin list"
      find("button[aria-label='List actions']").click
      find("button[aria-label='Unpin list']").click
    end

    assert_no_selector "#list_#{@last.id}[data-pinned]"
    assert_operator left_of(@last), :>, left_of(@middle)
  end

  test "a pinned list stays in view while the board scrolls sideways" do
    5.times { |i| @board.lists.create!(name: "Extra #{i}", position: 4 + i) }
    visit board_path(@board)

    pin(@first)
    before = left_of(@first)

    page.execute_script("document.getElementById('board_lists').scrollLeft = 10000")
    assert_operator page.evaluate_script("document.getElementById('board_lists').scrollLeft"), :>, 0,
      "the board needs to overflow for this test to mean anything"
    assert_in_delta before, left_of(@first), 1
  end

  # A list that has scrolled under a pinned one is clipped at the divider
  # (clip-path). A card lifted out of it must not stay inside that clip, or
  # it's cut off at the divider and drawn below the neighbouring lists.
  test "a card dragged out of a list under a pinned list isn't clipped" do
    scroll_first_under_pin

    ghost_clipped = page.evaluate_async_script(<<~JS, @first.id)
      const [listId, done] = arguments
      const card = document.querySelector(`#list_${listId} [data-controller~="drag"] > [data-id]`)
      const r = card.getBoundingClientRect()
      const x = r.right - 15, y = r.top + 15
      const fire = (target, type, dx, buttons) => {
        const o = { bubbles: true, cancelable: true, clientX: x + dx, clientY: y + dx / 2, button: 0, buttons, pointerId: 1, isPrimary: true }
        target.dispatchEvent(new PointerEvent("pointer" + type, o))
        target.dispatchEvent(new MouseEvent("mouse" + type, o))
      }
      const wait = ms => new Promise(resolve => setTimeout(resolve, ms))
      ;(async () => {
        fire(card, "down", 0, 1)
        for (let i = 1; i <= 8; i++) { await wait(30); fire(document, "move", i * 8, 1) }
        await wait(100)
        const ghost = document.querySelector(".sortable-fallback")
        let clipped = "no ghost"
        if (ghost) {
          clipped = false
          for (let el = ghost; el; el = el.parentElement) if (getComputedStyle(el).clipPath !== "none") clipped = true
        }
        for (let i = 7; i >= 0; i--) { await wait(30); fire(document, "move", i * 8, 1) }
        fire(document, "up", 0, 0)
        done(clipped)
      })()
    JS

    assert_equal false, ghost_clipped
  end

  test "pinning a list that is partly under a pinned list shows all of it" do
    scroll_first_under_pin
    pin(@first)

    assert_selector "#list_#{@first.id}[data-pinned]"
    assert_not clipped?(@first), "a pinned list kept the clip it had while unpinned"
  end

  # A clipped column is its own stacking context and cuts off whatever pokes
  # out of its left edge, menus included. Opening a menu there scrolls the
  # list clear of the divider first.
  test "opening a list's menu while it is under a pinned list shows the whole menu" do
    scroll_first_under_pin
    within("#header_list_#{@first.id}") do
      find("button[aria-label='List actions']").click
      # Its lists load after it opens and make it taller.
      assert_button @middle.name
    end

    assert_not clipped?(@first)
    hit = page.evaluate_script(<<~JS)
      (() => {
        const menu = document.querySelector("#header_list_#{@first.id} [data-dropdown-target='menu']")
        // Taller than the window, so each end is scrolled to before it's checked.
        return [["start", (r) => [r.left + 4, r.top + 20]], ["end", (r) => [r.left + r.width / 2, r.bottom - 8]]]
          .every(([block, point]) => {
            menu.scrollIntoView({ block, behavior: "instant" })
            return menu.contains(document.elementFromPoint(...point(menu.getBoundingClientRect())))
          })
      })()
    JS
    assert hit, "part of the menu is hidden behind something"
  end

  test "collapsing a list re-clips the list that slides under the pinned one" do
    scroll_first_under_pin
    assert_not clipped?(@middle)

    page.execute_script("document.querySelector('#list_#{@first.id} [aria-label=\"Collapse list\"]').click()")
    assert_eventually(message: "the list that slid under the pin was never clipped") { clipped?(@middle) }
  end

  test "a list dragged from under a pinned list isn't clipped while it moves" do
    scroll_first_under_pin

    ghost_clip = page.evaluate_async_script(<<~JS, @first.id)
      const [listId, done] = arguments
      const handle = document.querySelector(`#list_${listId} .handle`)
      const r = handle.getBoundingClientRect()
      const x = r.right - 80, y = r.top + 12
      const fire = (target, type, dx, buttons) => {
        const o = { bubbles: true, cancelable: true, clientX: x + dx, clientY: y, button: 0, buttons, pointerId: 1, isPrimary: true }
        target.dispatchEvent(new PointerEvent("pointer" + type, o))
        target.dispatchEvent(new MouseEvent("mouse" + type, o))
      }
      const wait = ms => new Promise(resolve => setTimeout(resolve, ms))
      ;(async () => {
        fire(handle, "down", 0, 1)
        for (let i = 1; i <= 6; i++) { await wait(30); fire(document, "move", i * 4, 1) }
        await wait(100)
        const ghost = document.querySelector(".sortable-fallback")
        const clip = ghost ? getComputedStyle(ghost).clipPath : "no ghost"
        for (let i = 5; i >= 0; i--) { await wait(30); fire(document, "move", i * 4, 1) }
        fire(document, "up", 0, 0)
        done(clip)
      })()
    JS

    assert_equal "none", ghost_clip
    assert_equal 1, @first.reload.position
  end

  # A pinned list is shown first by CSS `order`, not by moving it in the DOM,
  # so Tab has to be told to follow the screen: from the pinned list it goes
  # on to the list shown next to it, not to the one after it in the DOM.
  test "Tab moves through the lists in the order they're shown" do
    pin(@last)
    assert_selector "#list_#{@last.id}[data-pinned]"

    focus_tabbable(@last, :last)
    page.driver.browser.action.send_keys(:tab).perform
    assert_equal "list_#{@first.id}", focused_list, "Tab after the pinned list"

    focus_tabbable(@first, :first)
    page.driver.browser.action.key_down(:shift).send_keys(:tab).key_up(:shift).perform
    assert_equal "list_#{@last.id}", focused_list, "Shift+Tab before the first unpinned list"
  end

  # Pinning is this browser's view of the board, measured for the screen.
  # The printed board wraps its lists onto the page in their saved order, so
  # none of it applies there: no cut, no sticky column, no reordering.
  test "a printed board ignores pinning" do
    scroll_first_under_pin
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "print")

    styles = page.evaluate_script(<<~JS)
      [#{@first.id}, #{@last.id}].map(id => {
        const s = getComputedStyle(document.getElementById(`list_${id}`))
        return [s.clipPath, s.position, s.order, getComputedStyle(document.getElementById(`list_${id}`), "::after").content]
      })
    JS
    assert_equal ["none", "static", "0", "none"], styles[0], "the list under the pin"
    assert_equal ["none", "static", "0", "none"], styles[1], "the pinned list"
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "")
  end

  private
  # Pin a list, add a few so the board overflows, and scroll until @first
  # is partly under the pinned list (and so clipped at the divider).
  def scroll_first_under_pin
    5.times { |i| @board.lists.create!(name: "Extra #{i}", position: 4 + i) }
    visit board_path(@board)
    pin(@last)
    page.execute_script("document.getElementById('board_lists').scrollLeft = 150")
    assert_eventually(message: "@first never went under the pinned list") { clipped?(@first) }
  end

  def clipped?(list)
    page.evaluate_script("getComputedStyle(document.getElementById('list_#{list.id}')).clipPath") != "none"
  end

  # Focus the first or last control in a list that Tab can reach.
  def focus_tabbable(list, which)
    focused = page.evaluate_script(<<~JS)
      (() => {
        const all = Array.from(document.getElementById("list_#{list.id}").querySelectorAll(
          "a[href], button:not([disabled]), input:not([type=hidden]), textarea, select, [tabindex]"
        )).filter(el => el.tabIndex >= 0 && el.getClientRects().length && getComputedStyle(el).visibility !== "hidden")
        const el = #{which == :first ? "all[0]" : "all.at(-1)"}
        el.focus()
        return document.activeElement === el
      })()
    JS
    assert focused, "couldn't focus a control in #{list.name}"
  end

  def focused_list
    page.evaluate_script("document.activeElement.closest('#board_lists > *')?.id")
  end

  def pin(list)
    within("#header_list_#{list.id}") do
      find("button[aria-label='List actions']").click
      click_button "Pin list"
    end
  end

  def left_of(list)
    page.evaluate_script("document.getElementById('list_#{list.id}').getBoundingClientRect().left")
  end
end
