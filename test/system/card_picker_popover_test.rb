require "application_system_test_case"

# The Labels and Members pickers in the card modal stay open while you toggle
# several entries, like Trello's — so they must also stay PUT. They used to be
# anchored to the "+" button, which shifts right every time a pill/avatar is
# added beside it, so the popover slid sideways under the cursor and the next
# click landed outside it (closing it). They now anchor to the whole row.
class CardPickerPopoverTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Gets some labels")
    @label = labels(:one)

    sign_in_as users(:one)
    visit board_path(@board)

    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end

  # The Members picker lists the board's members under "Board members" and
  # moves one to "Card members" once added. Each section hides only while
  # its list is empty; the rule that did this matched nothing (Tailwind reads
  # `_` in a [...] class as a space), so both stayed hidden for good.
  test "the members picker shows the board's members, then the card's" do
    ada = User.create!(email: "picker_ada@example.com", password: "password", name: "Ada Picker")
    @board.board_users.create!(user: ada)
    visit board_path(@board) # so the picker includes Ada
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end

    find("button[aria-label='Add members']").click
    menu = find("button[aria-label='Add members']").ancestor("[data-controller~='dropdown']").find("[data-dropdown-target='menu']")
    within(menu) do
      assert_text "BOARD MEMBERS"
      assert_selector "#member_row_#{ada.id}", text: "Ada Picker"
      assert_no_text "CARD MEMBERS"

      find("#member_row_#{ada.id} button").click
      assert_text "CARD MEMBERS"
      assert_selector "#assigned_members_list #member_row_#{ada.id}", text: "Ada Picker"
    end
    assert_includes @card.reload.members, ada
  end

  test "the labels picker stays put and open while labels are toggled" do
    find("button[aria-label='Add labels']").click
    menu = find("button[aria-label='Add labels']").ancestor("[data-controller~='dropdown']").find("[data-dropdown-target='menu']")
    before = menu_left(menu)

    within(menu) { find("#label_row_#{@label.id} button", match: :first).click }

    # The pill appearing is what used to push the popover sideways.
    assert_selector "#card_labels_pills_#{@card.id} *", minimum: 1
    assert_eventually(message: "label never applied") { @card.reload.labels.include?(@label) }

    assert menu.visible?, "labels picker should still be open"
    assert_equal before, menu_left(menu), "labels picker moved after a label was added"
  end

  private

  def menu_left(menu)
    page.evaluate_script("Math.round(arguments[0].getBoundingClientRect().left)", menu)
  end
end
