require "application_system_test_case"

# Trello: clicking a member's avatar on a card opens their mini profile
# (name, and "Remove from card"); it doesn't remove them, or ask to, directly.
class CardMemberProfileTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    @card = lists(:one).cards.create!(title: "Has a member")
    @card.members << @user

    sign_in_as @user
    visit card_path(@card)
  end

  test "an avatar opens the member's mini profile, which removes them from the card" do
    find("button[aria-label='#{@user.display_name}']", match: :first).click

    within("[data-dropdown-target='menu']", text: "Remove from card") do
      assert_text @user.display_name
      click_button "Remove from card"
    end

    assert_eventually(message: "member never removed") { !@card.reload.members.include?(@user) }
  end
end
