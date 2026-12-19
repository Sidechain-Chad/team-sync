require "application_system_test_case"

# Trello: dragging on the board's empty background scrolls the lists sideways.
class BoardDragScrollTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    8.times { |i| @board.lists.create!(name: "Extra #{i}") }
    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "dragging the background scrolls the board" do
    lists = find("#board_lists")
    assert_equal 0, page.evaluate_script("document.getElementById('board_lists').scrollLeft")

    # Near the bottom of the lists row, below the (short) lists: background.
    page.driver.browser.action
      .move_to(lists.native, 0, 250)
      .click_and_hold
      .move_by(-400, 0)
      .release
      .perform

    assert_operator page.evaluate_script("document.getElementById('board_lists').scrollLeft"), :>, 100
  end
end
