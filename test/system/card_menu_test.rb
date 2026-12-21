require "application_system_test_case"

# Trello's card ⋯ menu (read 2026-12-21): Join / Leave, Move and Watch sit
# there alongside Copy, Share, Make template and Archive.
class CardMenuTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    @card = lists(:one).cards.create!(title: "Menu card")
    sign_in_as @user
    visit card_path(@card)
  end

  def open_menu
    verified_interaction("open the card actions", effect: -> { has_button?("Move") }) do
      find("button[aria-label='Card actions']").click
    end
  end

  test "Join adds you to the card and the item turns into Leave" do
    open_menu
    within("#card_actions_menu") { click_button "Join" }

    assert_eventually(message: "never joined") { @card.reload.members.include?(@user) }
    open_menu unless has_button?("Leave")
    assert_selector "#card_actions_menu button", text: "Leave", visible: :all
  end

  test "Move opens the Move card popover" do
    open_menu
    within("#card_actions_menu") { click_button "Move" }

    assert_selector "label", text: "Position"
    assert_button "Move", exact: true
  end
end
