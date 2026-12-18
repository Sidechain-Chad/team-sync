require "application_system_test_case"

# Card URLs, held to Trello (checked against trello.com on 2026-12-18):
#
#   * opening a card puts the card's own URL in the address bar, so it can be
#     copied, shared and bookmarked;
#   * that URL opened directly shows the card over its board (it used to show
#     the card over an empty page);
#   * Back closes the card again, and closing puts the board URL back.
class CardUrlTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Has an address")

    sign_in_as users(:one)
  end

  test "opening a card shows its URL and closing it restores the board's" do
    visit board_path(@board)
    open_card

    assert_current_path card_path(@card)

    verified_interaction("close via the X", effect: -> { has_no_selector?("[data-modal-target='dialog']") }) do
      find("a[aria-label='Close card']").click
    end
    assert_current_path board_path(@board)
    assert_selector "#board_lists"
  end

  test "a card URL opened directly shows the card over its board" do
    visit card_path(@card)

    assert_selector "[role='dialog'][aria-modal='true']"
    assert_selector "#card_modal_title_#{@card.id}", text: "Has an address"
    assert_selector "#board_lists", visible: :all
    assert_selector "#card_#{@card.id}", visible: :all

    press_escape
    assert_no_selector "[data-modal-target='dialog']"
    assert_current_path board_path(@board)
  end

  test "Back closes an open card" do
    visit board_path(@board)
    open_card
    assert_current_path card_path(@card)

    page.go_back

    assert_current_path board_path(@board)
    assert_no_selector "[data-modal-target='dialog']"
    assert_selector "#board_lists"
  end

  private

  def open_card
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end
end
