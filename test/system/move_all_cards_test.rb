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
