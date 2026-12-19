require "application_system_test_case"

# Trello's Attach popover takes a link as well as a file.
class CardLinksTest < ApplicationSystemTestCase
  test "paste a link with display text, see it listed, remove it" do
    card = lists(:one).cards.create!(title: "Has a spec")
    sign_in_as users(:one)
    visit card_path(card)

    verified_interaction("open the Attach popover", effect: -> { has_field?("Paste a link") }) do
      find("#quick_add_row button", text: "Attachment").click
    end
    fill_in "Paste a link", with: "example.com/spec"
    fill_in "Display text (optional)", with: "The spec"
    click_button "Insert link"

    assert_link "The spec", href: "https://example.com/spec"
    find("button[aria-label='Remove link The spec']").click
    assert_no_link "The spec"
    assert_equal 0, card.reload.links_count
  end
end
