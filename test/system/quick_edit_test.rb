require "application_system_test_case"

# Trello's quick card editor: the tile's pencil (or `e`) opens the card's
# title for editing in place, beside buttons for the common actions. It used
# to be a bare inline rename.
class QuickEditTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Quick one")
    @label = labels(:one)

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "the pencil opens the quick editor; Enter saves the title and closes it" do
    open_quick_edit

    title = find("#quick_edit textarea[name='card[title]']")
    assert_equal title, page.active_element
    title.send_keys [:control, "a"], "Quick and renamed", :enter

    assert_eventually(message: "title never saved") { @card.reload.title == "Quick and renamed" }
    assert_no_selector "#quick_edit textarea"
  end

  test "Edit labels opens the card with its labels picker showing" do
    open_quick_edit
    within("#quick_edit") { click_link "Edit labels" }

    assert_selector "#card_modal_title_#{@card.id}"
    assert_selector "#label_row_#{@label.id}"
    assert_no_selector "#quick_edit textarea"
  end

  test "Copy link copies the card's address and keeps the editor open" do
    open_quick_edit
    within("#quick_edit") do
      click_button "Copy link"
      assert_button "Link copied"
      assert_selector "[data-copied*='/cards/#{@card.id}-']"
      assert_link "Copy card"
    end
    assert_selector "#quick_edit textarea"
  end

  test "Escape closes the quick editor without saving" do
    open_quick_edit
    find("#quick_edit textarea").send_keys [:control, "a"], "Never mind"

    press_escape

    assert_no_selector "#quick_edit textarea"
    assert_equal "Quick one", @card.reload.title
  end

  test "Archive archives the card" do
    open_quick_edit
    within("#quick_edit") { click_button "Archive" }

    assert_eventually(message: "never archived") { @card.reload.archived_at.present? }
  end

  test "right-clicking a card opens the quick editor" do
    find("#card_#{@card.id} h4").right_click
    assert_selector "#quick_edit textarea[name='card[title]']"
  end

  test "the card menu's Share shows the card's link with a Copy button" do
    visit card_path(@card)
    find("button[aria-label='Card actions']").click
    click_button "Share"

    link = find("input[aria-label='Link to this card']")
    assert_equal card_url(@card, host: Capybara.current_session.server.host, port: Capybara.current_session.server.port), link.value
    assert_button "Copy"
  end

  private

  def open_quick_edit
    page.execute_script("arguments[0].querySelector('[tabindex=\"-1\"]').focus()", find("#card_#{@card.id}"))
    verified_interaction("open the quick editor", effect: -> { has_selector?("#quick_edit textarea") }) do
      find("#card_#{@card.id} a[aria-label='Edit card']").click
    end
  end
end
