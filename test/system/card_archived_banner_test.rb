require "application_system_test_case"

# Trello: archiving from inside a card leaves the card open with a "This card
# is archived." banner offering Send to board and Delete. The card used to
# close and drop you back on the board.
class CardArchivedBannerTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Wrap it up")

    sign_in_as users(:one)
  end

  test "archiving from the card keeps it open with the archived banner, and Send to board restores it" do
    visit board_path(@board)
    open_card

    find("button[aria-label='Card actions']").click
    click_button "Archive Card"

    assert_text "This card is archived."
    assert_selector "[data-modal-target='dialog']"
    assert_eventually(message: "never archived") { @card.reload.archived_at.present? }

    click_button "Send to board"

    assert_no_text "This card is archived."
    assert_selector "[data-modal-target='dialog']"
    assert_eventually(message: "never restored") { @card.reload.archived_at.nil? }
  end

  test "an archived card opened by URL shows the banner, and Delete removes it for good" do
    @card.archive!
    visit card_path(@card)

    assert_text "This card is archived."
    accept_confirm { click_button "Delete" }

    assert_no_selector "[data-modal-target='dialog']"
    assert_current_path board_path(@board)
    assert_eventually(message: "never deleted") { !Card.exists?(@card.id) }
  end

  private

  def open_card
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end
end
