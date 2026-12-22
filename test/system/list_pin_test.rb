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
    5.times { |i| @board.lists.create!(name: "Extra #{i}", position: 4 + i) }
    visit board_path(@board)
    pin(@last)

    page.execute_script("document.getElementById('board_lists').scrollLeft = 150")
    assert_selector "#list_#{@first.id}[style*='clip-path']"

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
        const clipped = ghost ? ghost.closest("[style*='clip-path']") !== null : "no ghost"
        for (let i = 7; i >= 0; i--) { await wait(30); fire(document, "move", i * 8, 1) }
        fire(document, "up", 0, 0)
        done(clipped)
      })()
    JS

    assert_equal false, ghost_clipped
  end

  private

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
