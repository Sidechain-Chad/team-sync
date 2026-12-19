require "application_system_test_case"

# Trello: Archived items opens as a panel over the right of the board (not a
# separate page), with a search box and Restore / Delete under each card.
class ArchivedItemsPanelTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @old   = @list.cards.create!(title: "Old launch notes").tap(&:archive!)
    @other = @list.cards.create!(title: "Retired idea").tap(&:archive!)

    sign_in_as users(:one)
    visit board_path(@board)
    find("button[aria-label='Board menu']").click
    within("[data-dropdown-target='menu']", text: "Activity") { click_link "Archived items" }
  end

  test "the panel opens over the board, searches, and restores" do
    within("#board_panel") do
      assert_selector "h2", text: "Archived items"
      assert_text "Old launch notes"
      assert_text "Retired idea"

      find("input[placeholder='Search archive']").send_keys "launch"
      assert_text "Old launch notes"
      assert_no_text "Retired idea"

      within("li", text: "Old launch notes") { click_button "Restore" }
      assert_no_text "Old launch notes"
    end
    assert_current_path board_path(@board)
    assert_eventually(message: "never restored") { @old.reload.archived_at.nil? }
  end

  test "Delete removes an archived card for good" do
    within("#board_panel") do
      accept_confirm { within("li", text: "Retired idea") { click_button "Delete" } }
      assert_no_text "Retired idea"
    end
    assert_eventually(message: "never deleted") { !Card.exists?(@other.id) }
  end

  test "Escape closes the panel" do
    assert_selector "#board_panel h2", text: "Archived items"
    page.execute_script("document.activeElement?.blur()")
    press_escape
    assert_no_selector "#board_panel h2"
  end
end

# Trello archives lists too; Archived items > Lists sends them back.
class ArchivedListsTest < ApplicationSystemTestCase
  test "Archive this list, then Send to board from Archived items" do
    board = boards(:one)
    list = board.lists.create!(name: "Parked list")
    sign_in_as users(:one)
    visit board_path(board)

    within("#header_list_#{list.id}") do
      find("button[aria-label='List actions']").click
      click_button "Archive this list"
    end
    assert_eventually(message: "list never archived") { list.reload.archived? }
    assert_no_selector "#list_#{list.id}"

    find("button[aria-label='Board menu']").click
    within("[data-dropdown-target='menu']", text: "Activity") { click_link "Archived items" }
    within("#board_panel") do
      click_button "Lists"
      within("li", text: "Parked list") { click_button "Send to board" }
      assert_no_text "Parked list"
    end
    assert_eventually(message: "list never restored") { !list.reload.archived? }
  end
end
