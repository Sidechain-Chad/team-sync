require "application_system_test_case"

# The board header, held to Trello:
#
#   * click the board's name to rename it in place (Enter or click away saves,
#     Escape discards) — it used to open a menu linking to a settings page;
#   * the board menu lives behind "…" at the right end of the header;
#   * Share opens a "Share board" dialog to invite people by email and manage
#     the members, rather than jumping to the settings page.
class BoardHeaderTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @owner = users(:one)
    sign_in_as @owner
    visit board_path(@board)
  end

  test "the board name renames in place; Escape discards" do
    find("#title_board_#{@board.id} a").click
    field = find("#title_board_#{@board.id} input[name='board[name]']")
    field.send_keys [:control, "a"], "Launch plan", :enter

    assert_selector "#title_board_#{@board.id} a", text: "Launch plan"
    assert_equal "Launch plan", @board.reload.name

    find("#title_board_#{@board.id} a").click
    find("#title_board_#{@board.id} input").send_keys [:control, "a"], "Oops"
    press_escape
    assert_selector "#title_board_#{@board.id} a", text: "Launch plan"
    assert_equal "Launch plan", @board.reload.name
  end

  test "the board menu opens from the … button at the right" do
    find("button[aria-label='Board menu']").click

    within("[data-dropdown-target='menu']", text: "Activity") do
      assert_selector "h3", text: "Menu"
      assert_link "Activity"
      assert_link "Archived items"
    end
  end

  test "Share opens a dialog that invites by email and removes members" do
    invitee = users(:two)
    click_link "Share"

    within("[role='dialog']", text: "Share board") do
      fill_in "Email address", with: invitee.email
      click_button "Share"

      assert_text invitee.display_name
    end
    assert @board.reload.members.include?(invitee)

    within("[role='dialog']", text: "Share board") do
      within("li", text: invitee.display_name) { click_button "Remove" }
      assert_no_text invitee.display_name
    end
    refute @board.reload.members.include?(invitee)

    press_escape
    assert_no_selector "[role='dialog']", text: "Share board"
    assert_selector "#board_lists"
  end

  # Trello: board menu > Change background swaps the board's background in
  # place. Picking a colour replaces an uploaded photo, as in Trello.
  test "Change background picks a new colour from the board menu" do
    find("button[aria-label='Board menu']").click
    click_button "Change background"
    click_button "Background 5"

    assert_eventually(message: "background never changed") { @board.reload.background_preset == 4 }
    assert_selector ".board-canvas.board-canvas-rich-4"
  end
end
