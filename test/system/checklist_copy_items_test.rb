require "application_system_test_case"

# Trello's Add checklist popover: "Copy items from…" another checklist on the board.
class ChecklistCopyItemsTest < ApplicationSystemTestCase
  test "a new checklist copies the chosen checklist's items" do
    source_card = lists(:one).cards.create!(title: "Release template")
    source = source_card.checklists.create!(title: "Release steps")
    source.checklist_items.create!(content: "Tag the build")
    card = lists(:one).cards.create!(title: "Release 2.0")

    sign_in_as users(:one)
    visit card_path(card)
    verified_interaction("open the Add checklist popover", effect: -> { has_select?("Copy items from…") }) do
      find("#quick_add_row button", text: "Checklist").click
    end
    select "Release steps", from: "Copy items from…"
    click_button "Add"

    assert_text "Tag the build"
    assert_equal ["Tag the build"], card.reload.checklists.first.checklist_items.map(&:content)
  end
end
