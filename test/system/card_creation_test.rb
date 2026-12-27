require "application_system_test_case"

# The bottom-of-list "Add a card" composer, held to Trello's behaviour:
#
#   * Enter adds the card (the help centre has always said so; the textarea
#     used to just insert a newline).
#   * The composer stays open, empty and focused afterwards, so a run of cards
#     can be typed one after another.
#   * Escape, the close button and a click elsewhere all close it.
#   * Enter on a blank title closes the composer, rather than a full-page
#     redirect with a "Title cannot be blank" flash.
#
# Also still pins the original bug this file was written for: cards/create's
# turbo_stream response once used `replace` on `list_<id>_new_card`, which is a
# turbo-frame, so the frame was destroyed and the second card took the whole
# board down with it. Every add below re-asserts that the frame survives.
#
# CABLE CAVEAT: the created tiles arrive by broadcast and broadcasts don't reach
# the browser here, so this asserts the composer, the frame and the board
# survive, plus the records — never that a card appears. See
# ApplicationSystemTestCase.
class CardCreationTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "Enter adds a card and keeps the composer open for the next one" do
    open_composer

    type_and_press_enter "First added card"
    assert_eventually(message: "first card was never created") { @list.cards.exists?(title: "First added card") }

    # The response swaps in a fresh composer: still open, empty, focused.
    assert_composer_open_and_empty
    assert_frame_and_board_intact

    type_and_press_enter "Second added card"
    assert_eventually(message: "second card was never created") { @list.cards.exists?(title: "Second added card") }

    assert_composer_open_and_empty
    assert_frame_and_board_intact
    assert_equal 1, @list.cards.where(title: "First added card").count
  end

  # trello.com/shortcuts: "shift + enter while submitting a card will open it
  # immediately after creation".
  test "Shift+Enter adds the card and opens it" do
    open_composer
    page.driver.browser.action.send_keys("Open me next").key_down(:shift).send_keys(:enter).key_up(:shift).perform

    assert_eventually(message: "card never created") { @list.cards.exists?(title: "Open me next") }
    card = @list.cards.find_by!(title: "Open me next")
    assert_selector "#card_modal_title_#{card.id}", text: "Open me next"
    assert_current_path card_path(card)
  end

  # Trello: "@" and "#" in the composer suggest members and labels; the
  # chosen ones are applied to the new card and leave its title.
  test "@ and # suggestions add a member and a label to the new card" do
    users(:one).update!(name: "Ada Lovelace")
    label = @board.labels.create!(color: "green", name: "Needs QA")
    visit board_path(@board)
    open_composer

    type_keys "Fix login @Ad"
    assert_selector "#list_#{@list.id}_new_card li", text: "Ada Lovelace"
    type_keys :enter
    type_keys "#Nee"
    assert_selector "#list_#{@list.id}_new_card li", text: "Needs QA"
    type_keys :enter
    assert_field "card[title]", with: "Fix login @Ada Lovelace #Needs QA "
    type_keys :enter

    assert_eventually(message: "card never created") { @list.cards.exists?(title: "Fix login") }
    card = @list.cards.find_by!(title: "Fix login")
    assert_includes card.members, users(:one)
    assert_includes card.labels, label
  end

  test "the Add card button still works and keeps the composer open" do
    open_composer
    find("#list_#{@list.id}_new_card textarea").fill_in with: "Clicked card"

    verified_interaction("submit the new card", effect: -> { @list.cards.exists?(title: "Clicked card") }, poll: 4) do
      find("#list_#{@list.id}_new_card button[type='submit']").click
    end

    assert_composer_open_and_empty
    assert_frame_and_board_intact
  end

  # Trello: Enter in an empty composer closes it (handy at the end of a run of
  # cards: type the last one, Enter, Enter).
  test "Enter on a blank title adds nothing and closes the composer" do
    open_composer
    count = @list.cards.count

    find("#list_#{@list.id}_new_card textarea").send_keys("   ", :enter)

    assert_trigger_shown
    assert_frame_and_board_intact
    sleep 0.3 # nothing to wait FOR; give a wrongly-fired request time to land
    assert_equal count, @list.cards.count
  end

  test "Escape closes the composer back to the trigger" do
    open_composer
    find("#list_#{@list.id}_new_card textarea").fill_in with: "Abandoned"

    press_escape

    assert_trigger_shown
    assert_frame_and_board_intact
    refute @list.cards.exists?(title: "Abandoned")

    # And it reopens: the frame is still a working frame.
    open_composer
  end

  test "the close button closes the composer without leaving the board" do
    open_composer
    find("#list_#{@list.id}_new_card button[aria-label='Cancel']").click

    assert_trigger_shown
    assert_frame_and_board_intact
  end

  test "clicking elsewhere on the board closes the composer" do
    open_composer
    find("#board_lists").click(x: 5, y: 5)

    assert_trigger_shown
    assert_frame_and_board_intact
  end

  private

  def open_composer
    verified_interaction("open the add-card composer", effect: -> { has_selector?("#list_#{@list.id}_new_card textarea") }) do
      find("#list_#{@list.id}_new_card a", text: "Add a card").click
    end
  end

  # Sent to the focused element without re-focusing it — the point is that the
  # composer is ALREADY focused after opening and after each add.
  def type_keys(*keys)
    page.driver.browser.action.send_keys(*keys).perform
  end

  def type_and_press_enter(text)
    page.driver.browser.action.send_keys(text, :enter).perform
  end

  # assert_field retries, so this waits out the create response swapping in
  # the fresh composer rather than racing it.
  def assert_composer_open_and_empty(value: "")
    within("#list_#{@list.id}_new_card") { assert_field "card[title]", with: value }
    assert_equal find("#list_#{@list.id}_new_card textarea"), page.active_element,
      "composer textarea should have focus"
  end

  def assert_trigger_shown
    assert_selector "#list_#{@list.id}_new_card a", text: "Add a card"
    assert_no_selector "#list_#{@list.id}_new_card textarea"
  end

  def assert_frame_and_board_intact
    assert_selector "turbo-frame#list_#{@list.id}_new_card", visible: :all
    assert_selector "#board_lists"
    assert_selector "#list_#{@list.id}_cards"
    assert_current_path board_path(@board)
  end

  # The suggestions were wired to the composer's @mention controller, whose
  # own list was closed: a click did nothing and the list just went away.
  test "clicking a #label suggestion puts the label in the title" do
    @board.labels.create!(color: "red", name: "Bug")
    visit board_path(@board)
    open_composer
    box = find("#list_#{@list.id}_new_card textarea")
    box.send_keys "Fix it #bu"
    find("[data-label-typeahead-target='dropdown'] li", text: "Bug").click

    assert_equal "Fix it #Bug ", box.value
  end
end
