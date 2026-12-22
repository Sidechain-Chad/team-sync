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
