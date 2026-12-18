require "application_system_test_case"

# Building a checklist from the keyboard, held to Trello (checked against
# trello.com on 2026-12-18):
#
#   * the Add checklist popover opens with its title field focused and
#     "Checklist" selected, so Enter accepts it;
#   * creating the checklist closes the popover and drops you into the new
#     checklist's "Add an item" field;
#   * each item added with Enter leaves that field focused and empty for the
#     next one.
#
# Before: focus stayed on the Checklist button (so Enter just closed the
# popover again), the popover stayed open after creating, and every added item
# re-rendered the checklist and dropped focus.
class ChecklistFlowTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Needs a checklist")

    sign_in_as users(:one)
    visit board_path(@board)

    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end

  test "a checklist and its items can be built without touching the mouse again" do
    verified_interaction("open the Add checklist popover", effect: -> { has_selector?("input[name='checklist[title]']") }) do
      find("#quick_add_row button", text: "Checklist").click
    end

    title = find("input[name='checklist[title]']")
    assert_equal title, page.active_element, "checklist title should be focused"
    assert_equal [0, "Checklist".length],
      page.evaluate_script("[document.activeElement.selectionStart, document.activeElement.selectionEnd]"),
      "checklist title should be selected"

    type_and_press_enter "Launch steps"

    assert_selector "h3", text: "Launch steps"
    assert_no_selector "input[name='checklist[title]']" # popover closed
    checklist = @card.checklists.find_by!(title: "Launch steps")
    assert_add_item_field_ready(checklist)

    type_and_press_enter "Write the post"
    assert_selector "#items_checklist_#{checklist.id}", text: "Write the post"
    assert_add_item_field_ready(checklist)

    type_and_press_enter "Schedule it"
    assert_selector "#items_checklist_#{checklist.id}", text: "Schedule it"
    assert_add_item_field_ready(checklist)

    assert_equal ["Write the post", "Schedule it"], checklist.checklist_items.order(:id).pluck(:content)
  end

  private

  def type_and_press_enter(text)
    page.driver.browser.action.send_keys(text, :enter).perform
  end

  def assert_add_item_field_ready(checklist)
    within("#checklist_#{checklist.id}") { assert_field "checklist_item[content]", with: "" }
    assert_equal find("#checklist_#{checklist.id} input[name='checklist_item[content]']"), page.active_element,
      "the new checklist's Add an item field should be focused"
  end
end
