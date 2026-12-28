require "application_system_test_case"

# A closed board can only be looked at. What the pages leave out and what the
# server refuses is in ClosedBoardReadOnlyTest; this is what only a browser does.
class ClosedBoardTest < ApplicationSystemTestCase
  MESSAGE = "This board is closed. Reopen it to make changes."

  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @next  = @board.lists.create!(name: "Next")
    @list.cards.destroy_all
    @card  = @list.cards.create!(title: "First card")
    @last  = @list.cards.create!(title: "Last card")
    sign_in_as users(:one)
  end

  test "shortcuts that change a card do nothing" do
    @board.close!
    visit board_path(@board)
    record_changes

    find("#card_#{@card.id}").hover
    # Every key that changes the card under the mouse, or opens something that does.
    ["1", " ", "c", "l", "m", "d", ",", ".", "<", ">", "n", "e"].each { |key| press key }
    press_with_control "c"
    press_with_control "v"

    # A key that still works, so the ones before it were heard.
    press "?"
    assert_text "Keyboard shortcuts"
    assert_equal [], changes
    assert_no_selector "#modal [role=dialog]"
    assert_equal ["card_#{@card.id}", "card_#{@last.id}"], cards_in(@list)
  end

  test "watching a card with its shortcut still works" do
    @board.close!
    visit board_path(@board)

    find("#card_#{@card.id}").hover
    press "s"
    assert_eventually(message: "the card isn't being watched") { @card.reload.watched_by?(users(:one)) }
  end

  test "shortcuts in an open card change nothing either" do
    @board.close!
    visit card_path(@card)
    assert_selector "[role=dialog]", text: "First card"
    record_changes

    ["1", " ", "c", "l", "m", "d", ".", "t", "-"].each { |key| press key }
    press "j" # the next card
    assert_selector "[role=dialog]", text: "Last card"
    assert_equal [], changes
  end

  test "cards and lists can't be dragged" do
    @board.close!
    visit board_path(@board)
    record_changes

    drag find("#card_#{@card.id}"), find("#list_#{@next.id}_cards")
    drag find("#list_#{@list.id}", text: "MyString"), find("#list_#{@next.id}", text: "Next")

    assert_equal [], changes
    assert_equal ["card_#{@card.id}", "card_#{@last.id}"], cards_in(@list)
  end

  test "a card's link can still be shared" do
    @board.close!
    visit card_path(@card)

    find("button[aria-label='Card actions']").click
    within("#card_actions_menu") { click_button "Share" }
    assert_field "Link to this card", with: /cards\/#{@card.id}/
  end

  # --- a tab opened before the board was closed ---

  test "a card moved in an old tab goes back, and it says why" do
    visit board_path(@board)
    @board.close!

    find("#card_#{@card.id}").hover
    press "."

    assert_text MESSAGE
    assert_eventually(message: "the card didn't go back: #{cards_in(@list)}") { cards_in(@list) == ["card_#{@card.id}", "card_#{@last.id}"] }
    assert_equal @list, @card.reload.list
  end

  test "a card added in an old tab keeps its title, and it says why" do
    visit board_path(@board)
    find("#list_#{@list.id}_new_card a", text: "Add a card").click
    fill_in "card[title]", with: "Too late"
    @board.close!

    click_button "Add card"

    assert_text MESSAGE
    assert_field "card[title]", with: "Too late"
  end

  test "a card renamed in an old tab isn't, and it says why" do
    visit card_path(@card)
    find("a[title='Rename card']").click
    find("#modal input[name='card[title]'], #modal textarea[name='card[title]']").set("Renamed")
    @board.close!

    find("#modal h3", text: "Comments and activity").click # clicking away saves

    assert_text MESSAGE
    assert_equal "First card", @card.reload.title
  end

  # These show the change before the server answers, so they have to undo it.

  test "a checklist item ticked in an old tab is unticked again" do
    item = @card.checklists.create!(title: "Shopping").checklist_items.create!(content: "Milk")
    visit card_path(@card)
    assert_selector "[role=dialog]", text: "Milk"
    @board.close!

    box = "#checklist_item_#{item.id} input[type=checkbox]"
    find(box).click

    assert_text MESSAGE
    assert_no_selector "#{box}:checked"
  end

  test "a label picked in an old tab is unpicked again" do
    visit card_path(@card)
    find("button[aria-label='Add labels']").click
    label = @board.labels.order(:id).first
    @board.close!

    within("#label_row_#{label.id}") do
      find("form button").click
      page.document.assert_text MESSAGE
      assert_selector "[data-label-toggle-target=empty]"
      assert_no_selector "[data-label-toggle-target=checked]"
    end
  end

  test "a label or member added by key in an old tab doesn't stay for the filter" do
    label = @board.labels.find_or_create_by!(color: "green")
    visit board_path(@board)
    @board.close!

    find("#card_#{@card.id}").hover
    press "1"
    assert_text MESSAGE
    press " "

    tile = "#card_#{@card.id} [data-filter-labels]"
    assert_eventually(message: "the filter still thinks it was saved") do
      find(tile)["data-filter-labels"].exclude?(label.id.to_s) && find(tile)["data-filter-members"].blank?
    end
  end

  test "pressing a label's key twice in an old tab leaves the card as it was" do
    label = @board.labels.find_or_create_by!(color: "green")
    visit board_path(@board)
    @board.close!

    find("#card_#{@card.id}").hover
    2.times { press "1" }
    assert_text MESSAGE
    settle

    assert_not_includes find("#card_#{@card.id} [data-filter-labels]")["data-filter-labels"].split, label.id.to_s
  end

  test "clearing the message keeps the title of a card that wasn't added" do
    visit board_path(@board)
    find("#list_#{@list.id}_new_card a", text: "Add a card").click
    find("#list_#{@list.id}_new_card textarea").send_keys "Buy milk"
    @board.close!
    click_button "Add card"
    assert_text MESSAGE

    find("#flash button[aria-label='Dismiss']").click

    assert_no_text MESSAGE
    assert_equal "Buy milk", find("#list_#{@list.id}_new_card textarea").value
  end

  test "a board setting switched in an old tab is switched back" do
    visit board_path(@board)
    find("button[aria-label='Board menu']").click
    click_button "Settings"
    assert_checked_field "board[card_covers]"
    @board.close!

    uncheck "board[card_covers]"

    assert_text MESSAGE
    assert_checked_field "board[card_covers]"
  end

  # These two send the change themselves, without Turbo.

  test "a location changed in an old tab says why it wasn't" do
    @card.update!(latitude: 51.5, longitude: -0.1, location_name: "Town Hall")
    visit card_path(@card)
    within("#quick_add_row") { click_button "Location" }
    @board.close!

    click_button "Remove current location"

    assert_text MESSAGE
    assert_equal "Town Hall", @card.reload.location_name
  end

  test "an image added to a description in an old tab says why it wasn't" do
    visit card_path(@card)
    click_link "Add a more detailed description..."
    assert_selector "#modal .ProseMirror"
    @board.close!

    # As if picked from the computer, which Selenium can't do to a hidden field.
    page.execute_script(<<~JS)
      const field = document.querySelector("[data-tiptap-target=fileInput]")
      const picked = new DataTransfer()
      picked.items.add(new File(["image"], "photo.png", { type: "image/png" }))
      field.files = picked.files
      field.dispatchEvent(new Event("change", { bubbles: true }))
    JS

    assert_text MESSAGE
  end

  private

  # Long enough for the answers to have been dealt with.
  def settle = sleep(0.5)

  def press(key)
    page.driver.browser.action.send_keys(key).perform
  end

  def press_with_control(key)
    page.driver.browser.action.key_down(:control).send_keys(key).key_up(:control).perform
  end

  def cards_in(list)
    page.evaluate_script("[...document.querySelectorAll('#list_#{list.id}_cards > [data-id]')].map((card) => card.id)")
  end

  def record_changes
    page.execute_script(<<~JS)
      window.changes = []
      const send = window.fetch
      window.fetch = (address, options = {}) => {
        const method = (options.method || "GET").toUpperCase()
        if (method !== "GET") window.changes.push(`${method} ${address}`)
        return send(address, options)
      }
    JS
  end

  def changes
    page.evaluate_script("window.changes")
  end
end
