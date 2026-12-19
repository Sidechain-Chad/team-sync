require "application_system_test_case"

# Trello's list menu: Move all cards in this list.
class MoveAllCardsTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list = lists(:one)
    @target = @board.lists.create!(name: "Later")
    @card = @list.cards.create!(title: "Goes with the rest")

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "picking a list moves every card there" do
    within("#header_list_#{@list.id}") do
      find("button[aria-label='List actions']").click
      click_button "Later"
    end

    assert_eventually(message: "cards never moved") { @card.reload.list_id == @target.id }
    assert_empty @list.reload.active_cards
  end
end

# Trello's list menu Watch, in the same menu.
class ListWatchMenuTest < ApplicationSystemTestCase
  test "Watch in the list menu starts watching the list" do
    board = boards(:one)
    list = lists(:one)
    sign_in_as users(:one)
    visit board_path(board)

    within("#header_list_#{list.id}") do
      find("button[aria-label='List actions']").click
      click_button "Watch"
      assert_button "Watching"
    end
    assert list.reload.watched_by?(users(:one))
  end
end

# Trello's list menu Move list: pick a position on the board.
class ListMoveMenuTest < ApplicationSystemTestCase
  test "Move list puts the list at the chosen position" do
    board = boards(:one)
    first = lists(:one)
    second = board.lists.create!(name: "Second list")
    sign_in_as users(:one)
    visit board_path(board)

    within("#header_list_#{second.id}") do
      find("button[aria-label='List actions']").click
      find("select[aria-label='Position for this list']").select("1")
      click_button "Move"
    end

    assert_eventually(message: "list never moved") { board.reload.lists.first == second }
    # The page re-renders after the redirect: wait for the new order.
    assert_eventually(message: "board never showed the new order") do
      page.evaluate_script("[...document.querySelectorAll('#board_lists > [id^=\"list_\"]')].map(e => e.id)").first(2) ==
        ["list_#{second.id}", "list_#{first.id}"]
    end
  end
end

# Review finding: the list menu's Move list and Move all cards pickers load
# once, so after the board changed they could offer a stale position (and
# move the list back) or a list that no longer exists. They reload on open.
class ListMenuPickersStayCurrentTest < ApplicationSystemTestCase
  test "reopening the list menu shows the current position and targets" do
    board = boards(:one)
    first = lists(:one)
    second = board.lists.create!(name: "Second list")
    third = board.lists.create!(name: "Third list")
    sign_in_as users(:one)
    visit board_path(board)

    open_menu(second)
    assert_selector "select[aria-label='Position for this list'] option[selected]", text: "2 (current)"
    assert_button "Third list"
    find("body").send_keys(:escape)

    # Someone else changes the board (broadcasts don't reach test browsers).
    second.insert_at(1)
    third.archive!

    open_menu(second)
    assert_selector "select[aria-label='Position for this list'] option[selected]", text: "1 (current)"
    assert_no_button "Third list"
    assert first # still on the board
  end

  private

  def open_menu(list)
    within("#header_list_#{list.id}") do
      verified_interaction("open the list menu", effect: -> { has_selector?("select[aria-label='Position for this list']") }) do
        find("button[aria-label='List actions']").click
      end
    end
  end
end
