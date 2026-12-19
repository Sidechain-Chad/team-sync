require "application_system_test_case"

# Trello: clicking a label on a board tile shows/hides label names (like `;`)
# rather than opening the card; inside a card, clicking a label pill or the
# due date opens that picker.
class LabelClicksTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Labelled", due_date: 2.days.from_now)
    @label = @board.labels.create!(color: "blue", name: "Design")
    @card.labels << @label

    sign_in_as users(:one)
    visit board_path(@board)
    page.execute_script("localStorage.removeItem('teamsync:labels-collapsed')")
    visit board_path(@board)
  end

  test "clicking a label on a tile toggles label names instead of opening the card" do
    within("#card_#{@card.id}") { find("[data-label-pill]", text: "Design").click }

    within("#card_#{@card.id}") { assert_no_text "Design" }
    assert_no_selector "[data-modal-target='dialog']"
  end

  test "inside a card, clicking a label opens the labels picker and the due date opens Dates" do
    visit card_path(@card)

    find("#card_labels_pills_#{@card.id} [data-label-pill]", text: "Design").click
    assert_selector "#label_row_#{@label.id}"
    press_escape

    find("#card_due_pill_#{@card.id}").click
    assert_selector "h3", text: "Dates"
  end
end
