require "application_system_test_case"

# Trello's list menu starts with "Add card", which opens the composer at the
# TOP of the list (the bottom "Add a card" adds at the end).
class ListMenuAddCardTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @top   = @list.active_cards.first || @list.cards.create!(title: "Already here")

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "List actions > Add card opens a composer above the first card" do
    within("#header_list_#{@list.id}") { find("button[aria-label='List actions']").click }
    click_button "Add card"

    composer = find("#list_#{@list.id}_cards textarea")
    assert_equal composer, page.active_element
    first_child = page.evaluate_script(<<~JS)
      [...document.querySelector("#list_#{@list.id}_cards").children].find(el => el.id || el.querySelector("textarea"))?.querySelector("textarea") ? "composer" : "card"
    JS
    assert_equal "composer", first_child

    page.driver.browser.action.send_keys("On top", :enter).perform
    # The create appends, then moves the card up (insert_at) as a second step,
    # so wait for the final position rather than just the record.
    assert_eventually(message: "card never landed at the top") { @list.cards.find_by(title: "On top")&.position == 1 }
  end
end
