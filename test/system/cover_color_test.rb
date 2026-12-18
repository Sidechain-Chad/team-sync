require "application_system_test_case"

# Trello covers can be a colour as well as an image: the card's Cover button
# offers colour swatches and Remove cover; the tile shows the colour band.
class CoverColorTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Colourful")
    sign_in_as users(:one)
  end

  test "Cover sets a colour cover, shown on the tile, and Remove cover clears it" do
    visit card_path(@card)
    find("#quick_add_row button", text: "Cover").click
    find("button[aria-label='Cover colour Purple']").click

    assert_eventually(message: "colour never set") { @card.reload.cover_color == "purple" }

    visit board_path(@board)
    assert_selector "#card_#{@card.id} [data-cover-color='purple']"

    visit card_path(@card)
    find("#quick_add_row button", text: "Cover").click
    click_button "Remove cover"
    assert_eventually(message: "colour never cleared") { @card.reload.cover_color.nil? }
  end
end
