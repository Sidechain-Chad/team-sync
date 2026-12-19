require "application_system_test_case"

# The card's comment box, held to Trello (checked against trello.com on
# 2026-12-18):
#
#   * Enter is a newline; Ctrl/Cmd+Enter (or Save) posts. It used to post on
#     plain Enter, so a multi-line comment needed Shift+Enter.
#   * A blank comment can't be posted (Trello's Save does nothing when empty).
#   * An unfinished comment is kept as a draft: close the card, come back, and
#     it's still there. Posting clears it.
class CommentComposerTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Talk about it")

    sign_in_as users(:one)
    visit board_path(@board)
    page.execute_script("localStorage.clear()")
    open_modal
  end

  test "Enter is a newline and Ctrl+Enter posts" do
    box = find("textarea[name='comment[content]']")
    box.click
    box.send_keys "First line", :enter, "Second line"

    sleep 0.3 # nothing to wait for: a wrongly-posted comment would land here
    assert_equal 0, @card.comments.count
    assert_field "comment[content]", with: "First line\nSecond line"

    box.send_keys [:control, :enter]

    assert_eventually(message: "comment never posted") { @card.comments.exists?(content: "First line\nSecond line") }
    assert_field "comment[content]", with: ""
  end

  test "a blank comment can't be posted" do
    box = find("textarea[name='comment[content]']")
    box.click
    box.send_keys "   ", [:control, :enter]

    sleep 0.3
    assert_equal 0, @card.comments.count
    assert_no_selector "#flash", text: "Content"
  end

  test "an unfinished comment survives closing and reopening the card" do
    box = find("textarea[name='comment[content]']")
    box.click
    box.send_keys "Half a thought"

    close_modal
    open_modal

    assert_field "comment[content]", with: "Half a thought"

    find("textarea[name='comment[content]']").send_keys [:control, :enter]
    assert_eventually(message: "comment never posted") { @card.comments.exists?(content: "Half a thought") }

    close_modal
    open_modal
    assert_field "comment[content]", with: ""
  end

  private

  def open_modal
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
    assert_selector "textarea[name='comment[content]']"
  end

  def close_modal
    verified_interaction("close the modal", effect: -> { has_no_selector?("[data-modal-target='dialog']") }) do
      find("a[aria-label='Close card']").click
    end
  end
end
