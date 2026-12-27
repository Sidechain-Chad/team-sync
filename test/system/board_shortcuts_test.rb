require "application_system_test_case"

# Trello's card shortcuts (trello.com/shortcuts, read 2026-12-18), for every
# feature TeamSync has. In Trello they act on the card under the mouse (or the
# arrow-key selection, or the open card), so most tests here hover a card and
# press a key.
#
# CABLE CAVEAT: several of these change the tile only via broadcast, which
# doesn't reach the browser in tests, so those assert on the record.
class BoardShortcutsTest < ApplicationSystemTestCase
  setup do
    @user  = users(:one)
    @board = boards(:one)
    @list  = lists(:one)
    @next_list = @board.lists.create!(name: "Next up")

    @first  = @list.cards.create!(title: "First card")
    @second = @list.cards.create!(title: "Second card")
    @green  = @board.labels.find_or_create_by!(color: "green") { |l| l.name = "" }

    sign_in_as @user
    visit board_path(@board)
  end

  test "c archives the hovered card" do
    hover_card @first
    press "c"
    assert_eventually(message: "card never archived") { @first.reload.archived_at.present? }
  end

  test "space assigns and unassigns yourself on the hovered card" do
    hover_card @first
    press " "
    assert_eventually(message: "never assigned") { @first.reload.members.include?(@user) }

    hover_card @first
    press " "
    assert_eventually(message: "never unassigned") { !@first.reload.members.include?(@user) }
  end

  test "number keys toggle labels by colour on the hovered card (1 is green)" do
    hover_card @first
    press "1"
    assert_eventually(message: "green never added") { @first.reload.labels.include?(@green) }

    press "1"
    assert_eventually(message: "green never removed") { !@first.reload.labels.include?(@green) }
  end

  test "s watches and unwatches the hovered card" do
    hover_card @first
    press "s"
    assert_eventually(message: "never watched") { @first.reload.watched_by?(@user) }
    press "s"
    assert_eventually(message: "never unwatched") { !@first.reload.watched_by?(@user) }
  end

  test "period moves the hovered card to the bottom of the next list, comma back" do
    @next_list.cards.create!(title: "Already there")
    visit board_path(@board) # so the new card is on the page
    hover_card @first
    press "."
    assert_eventually(message: "never moved right") { @first.reload.list_id == @next_list.id }
    assert_equal @next_list.cards.maximum(:position), @first.position

    press ","
    assert_eventually(message: "never moved back") { @first.reload.list_id == @list.id }
  end

  # Pin list (pinned_lists_controller.js) shows a pinned list first without
  # moving it in the DOM, so "the next list" has to follow the screen.
  test "with a list pinned, comma moves the card to the list beside it on screen" do
    page.execute_script("localStorage.setItem('teamsync:pinned-lists:#{@board.id}', JSON.stringify(['#{@next_list.id}']))")
    visit board_path(@board)
    assert_selector "#list_#{@next_list.id}[data-pinned]"

    hover_card @first
    press ","
    assert_eventually(message: "never moved to the pinned list on its left") { @first.reload.list_id == @next_list.id }
  ensure
    page.execute_script("localStorage.removeItem('teamsync:pinned-lists:#{@board.id}')")
  end

  # A collapsed list (list_collapse_controller.js) shows only a strip, so its
  # cards can't take focus or receive a card: the arrows and . skip it.
  test "arrow keys and period skip a collapsed list" do
    @next_list.cards.create!(title: "Hidden away")
    beyond = @board.lists.create!(name: "Beyond")
    far = beyond.cards.create!(title: "Far card")
    page.execute_script("localStorage.setItem('teamsync:list-collapsed:#{@next_list.id}', '1')")
    visit board_path(@board)
    assert_selector "#list_#{@next_list.id} [aria-label='Expand list']"

    page.execute_script("document.querySelector('#card_#{@first.id} [data-filter-due]').focus()")
    press :right
    assert_equal "card_#{far.id}", page.evaluate_script("document.activeElement.closest('turbo-frame[id^=\"card_\"]')?.id"),
      "ArrowRight should skip the collapsed list"

    # The arrow selection wins over hover, so clear it first.
    page.execute_script("document.activeElement.blur()")
    hover_card @first
    press "."
    assert_eventually(message: "never moved past the collapsed list") { @first.reload.list_id == beyond.id }
  ensure
    page.execute_script("localStorage.removeItem('teamsync:list-collapsed:#{@next_list.id}')")
  end

  # A card can still be open while its own list is collapsed (from its link,
  # a notification or search). `.` then means the list after that one on
  # screen, skipping collapsed lists, not the first list on the board.
  test "period on an open card in a collapsed list moves it to the next list" do
    hidden = @next_list.cards.create!(title: "In a collapsed list")
    beyond = @board.lists.create!(name: "Beyond")
    page.execute_script("localStorage.setItem('teamsync:list-collapsed:#{@next_list.id}', '1')")
    visit card_path(hidden)
    assert_selector "[data-modal-target='dialog']"

    press "."

    assert_eventually(message: "card never moved") { hidden.reload.list_id != @next_list.id }
    assert_equal beyond.id, hidden.list_id, "moved to the wrong list"
  ensure
    page.execute_script("localStorage.removeItem('teamsync:list-collapsed:#{@next_list.id}')")
  end

  test "angle brackets move the hovered card to the TOP of the adjacent list" do
    @next_list.cards.create!(title: "Already there")
    visit board_path(@board)
    hover_card @second
    press ">"
    assert_eventually(message: "never moved right") { @second.reload.list_id == @next_list.id }
    assert_equal 1, @second.position
  end

  test "n opens a composer right after the hovered card" do
    hover_card @first
    press "n"

    composer = find("#list_#{@list.id}_cards textarea")
    assert_equal composer, page.active_element
    # Directly after the first card, before the second.
    order = page.evaluate_script(<<~JS)
      [...document.querySelector("#list_#{@list.id}_cards").children]
        .map(el => el.id || (el.querySelector("textarea") ? "composer" : null)).filter(Boolean)
    JS
    at = order.index("card_#{@first.id}")
    assert_equal ["card_#{@first.id}", "composer", "card_#{@second.id}"], order[at, 3]
  end

  test "e opens the quick editor for the hovered card" do
    hover_card @first
    press "e"
    assert_selector "#quick_edit textarea[name='card[title]']"
  end

  test "l, m and d open the card with that picker showing" do
    hover_card @first
    press "l"
    assert_selector "[data-modal-target='dialog']"
    assert_selector "#label_row_#{@green.id}"
    press_escape # picker
    press_escape # card
    assert_no_selector "[data-modal-target='dialog']"

    hover_card @first
    press "m"
    assert_selector "button[aria-label='Add members'][aria-expanded='true']"
    press_escape
    press_escape

    hover_card @first
    press "d"
    assert_selector "button[aria-label='Set due date'][aria-expanded='true']"
  end

  test "inside an open card, right and left open the next and previous card" do
    hover_card @first
    press :enter
    assert_selector "#card_modal_title_#{@first.id}"

    press :right
    assert_selector "#card_modal_title_#{@second.id}"
    assert_current_path card_path(@second)

    press "k"
    assert_selector "#card_modal_title_#{@first.id}"
  end

  test "inside an open card, t edits the title and - opens Add checklist" do
    hover_card @first
    press :enter
    assert_selector "#card_modal_title_#{@first.id}"

    press "-"
    assert_selector "input[name='checklist[title]']"
    press_escape

    press "t"
    assert_selector "#modal_title_card_#{@first.id} input[name='card[title]']"
  end

  test "b opens the board switcher" do
    press "b"
    assert_selector "turbo-frame#modal", text: /boards/i
  end

  test "semicolon toggles label names on the board" do
    @first.labels << @board.labels.create!(color: "blue", name: "Design")
    visit board_path(@board)
    page.execute_script("localStorage.removeItem('teamsync:labels-collapsed')")
    visit board_path(@board)

    within("#card_#{@first.id}") { assert_text "Design" }
    press ";"
    within("#card_#{@first.id}") { assert_no_text "Design" }
    press ";"
    within("#card_#{@first.id}") { assert_text "Design" }
  end

  test "a number key works for a label created after the page loaded" do
    @board.labels.where(color: "sky").destroy_all
    visit board_path(@board)

    # Create a sky label from a card, without reloading the board.
    hover_card @first
    press "l"
    click_link "Create a new label"
    within("#new_label_row") do
      fill_in "label[name]", with: "Fresh"
      find("input[aria-label='Sky']", visible: :all).ancestor("label").click
      click_button "Create"
    end
    assert_eventually(message: "label never created") { @board.labels.exists?(color: "sky", name: "Fresh") }
    press_escape
    press_escape
    assert_no_selector "[data-modal-target='dialog']"

    hover_card @second
    press "7" # sky
    sky = @board.labels.find_by!(color: "sky")
    assert_eventually(message: "sky never applied") { @second.reload.labels.include?(sky) }
  end

  # trello.com/shortcuts: Ctrl/Cmd+C or X over a card, Ctrl/Cmd+V over a list.
  test "Ctrl+C over a card and Ctrl+V over another list pastes a copy there" do
    hover_card @first
    press_combo "c"
    find("#list_#{@next_list.id}_cards").hover
    press_combo "v"

    assert_eventually(message: "copy never made") { @next_list.cards.exists?(title: "First card") }
    assert_equal @list.id, @first.reload.list_id
    assert_no_selector "[data-modal-target='dialog']" # pasting doesn't open the copy
  end

  test "Ctrl+X over a card and Ctrl+V over another list moves it there" do
    hover_card @first
    press_combo "x"
    find("#list_#{@next_list.id}_cards").hover
    press_combo "v"

    assert_eventually(message: "card never moved") { @first.reload.list_id == @next_list.id }
  end

  private

  def press_combo(key)
    page.driver.browser.action.key_down(:control).send_keys(key).key_up(:control).perform
  end

  def hover_card(card)
    find("#card_#{card.id} h4").hover
  end

  def press(key)
    page.driver.browser.action.send_keys(key).perform
  end

  # Archived cards keep their positions in the list, unseen: a bottom counted
  # from the tiles on screen fell short of them, above the cards in view.
  test "period reaches the bottom of a list that has archived cards" do
    3.times { |n| @next_list.cards.create!(title: "Archived #{n}").archive! }
    @next_list.cards.create!(title: "A")
    @next_list.cards.create!(title: "B")
    visit board_path(@board)
    hover_card @first
    press "."

    assert_eventually(message: "never moved") { @first.reload.list_id == @next_list.id }
    assert_equal ["A", "B", "First card"], @next_list.active_cards.reload.map(&:title)
  end
end
