require "application_system_test_case"

# Smaller Trello behaviours inside a card:
#   * Ctrl/Cmd+Enter saves the description (trello.com/shortcuts: "Save text");
#   * a checklist can hide its checked items;
#   * Reply under someone else's comment starts a comment mentioning them.
class CardSmallBehavioursTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Small things")
    sign_in_as users(:one)
  end

  test "Ctrl+Enter saves the description" do
    visit card_path(@card)
    find("#description_card_#{@card.id} a", match: :first).click
    assert_selector ".ProseMirror"
    page.driver.browser.action.send_keys("Saved with the keyboard").key_down(:control).send_keys(:enter).key_up(:control).perform

    assert_eventually(message: "description never saved") { @card.reload.description.to_s.include?("Saved with the keyboard") }
    assert_no_selector ".ProseMirror"
  end

  test "Hide checked items hides done items and Show brings them back" do
    checklist = @card.checklists.create!(title: "Steps")
    checklist.checklist_items.create!(content: "Done step", completed: true)
    checklist.checklist_items.create!(content: "Open step")
    visit card_path(@card)

    within("#checklist_#{checklist.id}") do
      click_button "Hide checked items"
      assert_no_text "Done step"
      assert_text "Open step"
      click_button "Show checked items (1)"
      assert_text "Done step"
    end
  end

  test "Reply under someone else's comment starts a mention of them" do
    BoardUser.create!(board: @board, user: users(:two))
    users(:two).update!(name: "Grace Hopper")
    theirs = @card.comments.create!(content: "Looks good", user: users(:two))
    visit card_path(@card)

    within("#comment_#{theirs.id}") { click_button "Reply" }
    box = find("textarea[name='comment[content]']")
    assert_equal "@Grace Hopper ", box.value
    assert_equal box, page.active_element
  end

  test "Convert to card turns a checklist item into a card in the same list" do
    checklist = @card.checklists.create!(title: "Steps")
    item = checklist.checklist_items.create!(content: "Becomes a card")
    visit card_path(@card)

    within("#checklist_item_#{item.id}") do
      find("input[type='checkbox']").send_keys(:shift) # focus the row to reveal its actions
      find("button[aria-label='Convert to card']").click
    end

    assert_no_selector "#checklist_item_#{item.id}"
    assert @card.list.cards.exists?(title: "Becomes a card")
  end
end
