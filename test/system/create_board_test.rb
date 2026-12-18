require "application_system_test_case"

# Creating a board, held to Trello: Create → Create board opens a popover
# with a background picker and a title (focused; Create stays disabled until
# there is one). The new board opens empty, with the add-list field focused.
class CreateBoardTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    sign_in_as @user
    visit boards_path
  end

  test "Create → Create board makes a board from the popover and lands on it ready for a list" do
    within("header, nav", match: :first) { click_button "Create" }
    click_button "Create board"

    title = find("input[name='board[name]']", match: :first)
    assert_equal title, page.active_element
    create = find("input[type='submit'][value='Create']", match: :first)
    assert create.disabled?, "Create should wait for a title"

    find("label[for='create_board_nav_preset_2']").click
    title.send_keys "Launch plan"
    refute create.disabled?
    create.click

    assert_eventually(message: "board never created") { @user.boards.exists?(name: "Launch plan") }
    board = @user.boards.find_by!(name: "Launch plan")
    assert_current_path board_path(board)
    assert_equal 2, board.background_preset
    assert_equal 0, board.lists.count
    assert_equal find("#new_list_form input[name='list[name]']"), page.active_element
  end

  test "the Create new board tile opens the same form" do
    click_link_or_button "Create new board"
    assert_selector "input[name='board[name]']"
    assert_current_path boards_path # a popover, not the old full-page form
  end
end
