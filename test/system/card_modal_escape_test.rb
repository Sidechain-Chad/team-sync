require "application_system_test_case"

# Escape inside the card modal, held to Trello (checked against trello.com on
# 2026-12-18). Escape peels one layer at a time:
#
#   * in the title       -> the edit is discarded, the card stays open
#   * in the description -> the editor closes with the draft kept (Trello shows
#                           an "Unsaved changes" badge and restores the draft
#                           when the editor is reopened), the card stays open
#   * in the comment box -> the box loses focus, the card stays open
#   * with nothing being edited -> the card closes
#
# It used to close the card from every field, silently discarding a
# half-written description or comment. (card_modal_close_test covers the
# plain Escape-to-close case.)
class CardModalEscapeTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Original title")

    sign_in_as users(:one)
    visit board_path(@board)
    open_modal
  end

  test "Escape in the title discards the edit and keeps the card open" do
    start_title_edit
    field = find("#modal_title_card_#{@card.id} input[name='card[title]']")
    field.send_keys [:control, "a"], "Changed my mind"

    press_escape

    assert_selector "#modal_title_card_#{@card.id} h2", text: "Original title"
    assert_modal_stays_open
    assert_equal "Original title", @card.reload.title

    press_escape
    assert_modal_closed
  end

  test "the description editor is focused as soon as it opens" do
    open_description_editor

    assert page.evaluate_script("document.activeElement.isContentEditable"),
      "expected the description editor to have focus"
  end

  test "Escape in the description closes the editor, keeps the draft and keeps the card open" do
    open_description_editor
    page.driver.browser.action.send_keys("A half-written thought").perform

    press_escape

    assert_no_selector ".ProseMirror"
    assert_modal_stays_open
    assert_text "Unsaved changes"
    assert_nil @card.reload.description.presence

    # Reopening brings the draft back.
    open_description_editor
    assert_selector ".ProseMirror", text: "A half-written thought"

    # Saving clears the draft marker.
    click_button "Save"
    assert_eventually(message: "description never saved") { @card.reload.description.to_s.include?("A half-written thought") }
    assert_no_text "Unsaved changes"
  end

  # Same draft path, different trigger: opening another popover used to click
  # the editor's Cancel link and silently discard the text.
  test "opening another popover while editing the description keeps the draft" do
    open_description_editor
    page.driver.browser.action.send_keys("Typed before opening labels").perform

    find("button[aria-label='Add labels']").click

    assert_no_selector ".ProseMirror"
    assert_text "Unsaved changes"

    press_escape # close the labels popover
    open_description_editor
    assert_selector ".ProseMirror", text: "Typed before opening labels"
  end

  # Ticking a label replaces its row, so focus falls back to <body> and the
  # popover's own Escape listener (which needs focus inside it) never hears
  # the key. The board-level chain must still close the popover first.
  test "Escape closes an open picker before the card, even after focus was lost" do
    label = labels(:one)
    find("button[aria-label='Add labels']").click
    find("#label_row_#{label.id} button", match: :first).click
    assert_eventually(message: "label never applied") { @card.reload.labels.include?(label) }
    # Wait for the server's re-render of the row (its toggle is now a DELETE):
    # that swap is what drops focus to <body>. Pressing Escape before it lands
    # tests nothing.
    assert_selector "#label_row_#{label.id} input[name='_method'][value='delete']", visible: :all
    assert_equal "BODY", page.evaluate_script("document.activeElement.tagName")

    press_escape

    assert_modal_stays_open
    assert_no_selector "#label_row_#{label.id}" # picker closed

    press_escape
    assert_modal_closed
  end

  test "Escape in the comment box keeps the card open and the draft intact" do
    field = find("textarea[name='comment[content]']")
    field.click
    field.send_keys "Not finished yet"

    press_escape

    assert_modal_stays_open
    assert_field "comment[content]", with: "Not finished yet"
    refute_equal field, page.active_element
  end

  private

  def open_modal
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
    assert_modal_open
  end

  def start_title_edit
    verified_interaction("start editing the modal title", effect: -> { has_selector?("#modal_title_card_#{@card.id} input") }) do
      find("#modal_title_card_#{@card.id} a").click
    end
  end

  def open_description_editor
    verified_interaction("open the description editor", effect: -> { has_selector?(".ProseMirror") }) do
      find("#description_card_#{@card.id} a", match: :first).click
    end
  end

  def assert_modal_open
    assert_selector "[role='dialog'][aria-modal='true']"
  end

  # Asserting that something DIDN'T happen needs a window for it to have
  # happened in: closing the modal is an async frame visit, so checking straight
  # after Escape passes even when the card is about to close (this file's first
  # version did exactly that). Not a wait-until-green sleep: there is no
  # positive event to wait for.
  def assert_modal_stays_open
    sleep 0.5
    assert_modal_open
  end

  def assert_modal_closed
    assert_no_selector "[data-modal-target='dialog']"
    assert_current_path board_path(@board)
  end
end
