require "application_system_test_case"

# "Add another list", held to Trello: Escape abandons what was typed and closes
# the composer (here: clears and blurs the field, which is what collapses it
# back into the translucent trigger).
#
# Adding lists themselves is broadcast, so — see ApplicationSystemTestCase —
# a new list never appears in a system test and is asserted on the record.
class ListComposerTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "Escape clears and closes the add-list composer" do
    field = find("#new_list_form input[name='list[name]']")
    field.click
    field.send_keys "Never mind"

    press_escape

    assert_field "list[name]", with: ""
    refute_equal field, page.active_element, "add-list field should have lost focus"
    refute @board.lists.exists?(name: "Never mind")
  end

  # Inline rename shares autosubmit#revert with the card title (see
  # card_modal_escape_test): Escape discards the edit, it does not save it.
  test "Escape in a list rename discards the edit" do
    list = lists(:one)
    original = list.name

    verified_interaction("start renaming the list", effect: -> { has_selector?("#header_list_#{list.id} input[name='list[name]']") }) do
      find("#header_list_#{list.id} a", text: original).click
    end
    find("#header_list_#{list.id} input[name='list[name]']").send_keys [:control, "a"], "Renamed by accident"

    press_escape

    assert_selector "#header_list_#{list.id} a", text: original
    assert_equal original, list.reload.name
  end

  test "Enter still adds a list and keeps the composer ready for the next" do
    field = find("#new_list_form input[name='list[name]']")
    field.click
    field.send_keys "Fresh list", :enter

    assert_eventually(message: "list was never created") { @board.lists.exists?(name: "Fresh list") }
    assert_field "list[name]", with: ""
  end
end
