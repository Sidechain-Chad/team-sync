require "application_system_test_case"

# Archiving a card is reversible (the board's archive view restores it), so —
# as in Trello — it happens on the click, with no "are you sure?" dialog.
# Permanent deletes elsewhere keep their confirmations.
#
# A stray confirm dialog would make Selenium raise UnexpectedAlertOpenError
# here, which is the regression this guards.
#
# CABLE CAVEAT: the tile is removed by broadcast, which doesn't reach the
# browser in tests, so this asserts on the record.
class CardArchiveTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Done and dusted", completed: true)

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "archiving a completed card from its tile asks no question" do
    tile = find("#card_#{@card.id}")
    # The action cluster is opacity-0 until hover or focus-within, and
    # Selenium's hover doesn't reliably trigger group-hover here. Focus the
    # card surface (what the arrow-key shortcuts do) to reveal it, then make a
    # real click.
    page.execute_script("arguments[0].querySelector('[tabindex=\"-1\"]').focus()", tile)

    verified_interaction("archive from the tile", effect: -> { @card.reload.archived_at.present? }, poll: 4) do
      tile.find("button[aria-label='Archive card']").click
    end
  end

  test "archiving from the card modal asks no question" do
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end

    find("button[aria-label='Card actions']").click
    verified_interaction("archive from the modal", effect: -> { @card.reload.archived_at.present? }, poll: 4) do
      click_button "Archive Card"
    end
  end
end
