require "application_system_test_case"

# Moves and new cards show on the board before the server has saved them, so
# each has to undo itself when it isn't saved. Offline is the easy way to fail
# one; a server error takes the same path. (A dragged card: CardDragTest.)
class UnsavedMovesTest < ApplicationSystemTestCase
  setup do
    @board  = boards(:one)
    @list   = lists(:one)
    @next   = @board.lists.create!(name: "Next")
    @last   = @board.lists.create!(name: "Last")
    @first  = @list.cards.create!(title: "First card")
    @second = @list.cards.create!(title: "Second card")

    sign_in_as users(:one)
    visit board_path(@board)
  end

  teardown { go_online }

  test "a list dragged while offline goes back" do
    before = shown_lists
    # Recorded from the page, so a drag that never happened can't pass.
    page.execute_script(<<~JS)
      new MutationObserver(() => window.listMoved = true).observe(document.getElementById("board_lists"), { childList: true })
    JS
    go_offline

    drag find("#list_#{@list.id} .handle"), find("#list_#{@last.id} .handle")

    assert page.evaluate_script("window.listMoved"), "the drag never happened, so this proves nothing"
    assert_eventually(message: "the list stayed where it was dropped: #{shown_lists}") { shown_lists == before }
  end

  test "a list dragged while online stays" do
    drag find("#list_#{@list.id} .handle"), find("#list_#{@last.id} .handle")

    assert_eventually(message: "the move was never saved") { @list.reload.position > @next.reload.position }
    # Saving re-renders the list, so it's briefly off the page.
    assert_eventually(message: "the list didn't stay: #{shown_lists}") do
      shown_lists.first(2) == ["list_#{@next.id}", "list_#{@list.id}"]
    end
  end

  # The last card is the case that matters: "put it at the end" once meant
  # after the Add a card button.
  test "a card moved by keyboard while offline goes back to its own place" do
    before = children_of(@list)
    go_offline

    page.execute_script("document.getElementById('card_#{@second.id}').addEventListener('focusin', () => window.cardMoved = true)")
    find("#card_#{@second.id}").hover
    page.driver.browser.action.send_keys(".").perform

    assert_eventually(message: "the key did nothing, so this proves nothing") { page.evaluate_script("window.cardMoved") }
    assert_eventually(message: "the card didn't go back: #{children_of(@list)}") { children_of(@list) == before }
  end

  # On a stalled connection both moves are waiting before either fails. Undoing
  # each one separately left the card in the middle list, where it never was.
  test "a card moved twice before either move fails goes back to where it was saved" do
    before = children_of(@list)
    hold_requests
    find("#card_#{@second.id}").hover
    2.times { page.driver.browser.action.send_keys(".").perform }
    assert_selector "#list_#{@last.id}_cards #card_#{@second.id}"

    go_offline
    page.execute_script("window.held.forEach(({ fail }) => fail())")

    assert_eventually(message: "the card didn't go back: #{children_of(@list)}") { children_of(@list) == before }
  end

  test "when only the first of two moves is saved, the card is shown there" do
    hold_requests
    find("#card_#{@second.id}").hover
    2.times { page.driver.browser.action.send_keys(".").perform }
    assert_selector "#list_#{@last.id}_cards #card_#{@second.id}"

    @second.update!(list: @next)
    page.execute_script("window.held[1].fail(); window.held[0].save()")

    assert_selector "#list_#{@next.id}_cards #card_#{@second.id}"
  end

  test "two cards that both fail to move go back in their old order" do
    before = children_of(@list)
    hold_requests
    [@first, @second].each { |card| press_on(card, ".") }
    assert_selector "#list_#{@next.id}_cards #card_#{@second.id}"

    go_offline
    page.execute_script("window.held.forEach(({ fail }) => fail())")

    assert_eventually(message: "wrong order: #{children_of(@list)}") { children_of(@list) == before }
  end

  # A teammate's change re-renders the list while its own move is waiting.
  test "a list re-rendered while its move is waiting goes back once" do
    before = shown_lists
    hold_requests
    drag find("#list_#{@list.id} .handle"), find("#list_#{@last.id} .handle")
    page.execute_script(<<~JS)
      const list = document.getElementById("list_#{@list.id}")
      list.replaceWith(list.cloneNode(true))
      window.held[0].fail()
    JS

    assert_eventually(message: "expected #{before}, got #{shown_lists}") { shown_lists == before }
  end

  test "a card deleted while its move is waiting stays deleted" do
    hold_requests
    press_on(@second, ".")
    @second.destroy!
    page.execute_script("document.getElementById('card_#{@second.id}').remove(); window.held[0].answer(404)")

    sleep 0.5 # nothing to wait for: it used to reappear here
    assert_no_selector "#card_#{@second.id}"
  end

  # That's a 404 too, but the card is still where it was.
  test "a card dropped in a list that was just archived goes back" do
    before = children_of(@list)
    hold_requests
    press_on(@second, ".")
    @next.update!(archived_at: Time.current)
    page.execute_script("document.getElementById('list_#{@next.id}').remove(); window.held[0].answer(404)")

    assert_eventually(message: "the card is missing: #{children_of(@list)}") { children_of(@list) == before }
  end

  test "once back online the board shows what the server has" do
    go_offline
    press_on(@second, ".")
    @next.cards.create!(title: "Added by a teammate")
    go_online

    assert_selector "#list_#{@next.id}_cards", text: "Added by a teammate"
    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}"
  end

  test "a refresh that was overtaken by a newer one is ignored" do
    page.execute_script(<<~JS)
      const real = window.fetch
      window.refreshed = []
      // Hold the first refresh back; let the second straight through.
      window.fetch = async (...args) => {
        const response = await real(...args)
        if (!String(args[0]).includes("/boards/")) return response
        window.refreshed.push(args[0])
        if (window.refreshed.length === 1) await new Promise((resolve) => window.letFirstThrough = resolve)
        return response
      }
    JS
    hold_requests
    press_on(@second, ".")
    page.execute_script("window.held[0].fail()")
    assert_eventually(message: "never refreshed") { page.evaluate_script("!!window.letFirstThrough") }

    press_on(@first, ".")
    @first.update!(list: @next)
    page.execute_script("window.held[1].save()")
    assert_eventually(message: "never refreshed again") { page.evaluate_script("window.refreshed.length") == 2 }
    assert_selector "#list_#{@next.id}_cards #card_#{@first.id}"

    page.execute_script("window.letFirstThrough()")
    sleep 0.5 # nothing to wait for: the old answer used to be shown here
    assert_selector "#list_#{@next.id}_cards #card_#{@first.id}"
  end

  # Focus lost to the page turns the next letters into shortcuts: "c" archives.
  test "undoing a list move leaves someone typing in another list alone" do
    above = @next.cards.create!(title: "Above")
    @next.cards.create!(title: "Below")
    visit board_path(@board)
    hold_requests
    drag find("#list_#{@list.id} .handle"), find("#list_#{@last.id} .handle")
    moved = shown_lists
    press_on(above, "n")
    find("#list_#{@next.id}_cards textarea").send_keys "Half"
    go_offline
    page.execute_script("window.held[0].fail()")

    assert_eventually(message: "never put back") { shown_lists != moved }
    page.driver.browser.action.send_keys(" typed").perform
    assert_equal "Half typed", find("#list_#{@next.id}_cards textarea").value
  end

  # The name saves when its field loses focus, which taking the list out of the
  # page to move it does.
  test "undoing a list move doesn't save its half-typed name" do
    name = @list.name
    hold_requests
    drag find("#list_#{@list.id} .handle"), find("#list_#{@last.id} .handle")
    moved = shown_lists
    find("#list_#{@list.id} a[href='#{edit_list_path(@list)}']").click
    field = find("#list_#{@list.id} input[name='list[name]']")
    field.send_keys [:control, "a"], "Spr"
    page.execute_script("window.held[0].fail()")
    sleep 0.5 # nothing to wait for: it used to be saved here

    assert_equal name, @list.reload.name
    assert_equal "Spr", field.value
    field.send_keys :escape
    assert_eventually(timeout: 10, message: "never put back") { shown_lists != moved }
    assert_equal name, @list.reload.name
  end

  # Otherwise the next shortcut acts on whichever card is under the mouse.
  test "the selected card stays selected when the board refreshes" do
    hold_requests
    press_on(@first, ".")
    page.execute_script(<<~JS)
      document.querySelector("#card_#{@second.id} [data-filter-due]").focus()
      window.fresh = document.getElementById("card_#{@second.id}")
      window.held[0].fail()
    JS

    assert_eventually(message: "never refreshed") { page.evaluate_script("!window.fresh.isConnected") }
    assert_eventually(message: "nothing is selected") { page.evaluate_script("document.activeElement.closest('turbo-frame')?.id") == "card_#{@second.id}" }
  end

  test "a card dropped just after its new list was re-rendered is still moved" do
    card = find("#card_#{@second.id}")
    page.driver.browser.action.move_to(card.native).click_and_hold(card.native).pause(duration: 0.1).move_by(0, 5)
        .pause(duration: 0.1).move_to(find("#list_#{@next.id}_cards").native).pause(duration: 0.1).move_by(0, 5).pause(duration: 0.3).perform
    assert_selector "#list_#{@next.id}_cards #card_#{@second.id}"
    # Dropped in the same moment: soon after, Sortable moves it to the new copy.
    page.execute_script(<<~JS)
      const list = document.getElementById("list_#{@next.id}")
      const fresh = list.cloneNode(true)
      fresh.querySelector("#card_#{@second.id}").remove()
      list.replaceWith(fresh)
      document.dispatchEvent(new PointerEvent("pointerup", { bubbles: true, pointerId: 1, pointerType: "mouse" }))
    JS
    page.driver.browser.action.release.perform

    assert_eventually(message: "the move was thrown away") { @second.reload.list_id == @next.id }
  end

  test "a list replaced in the middle of its drag ends up where the server has it" do
    before = shown_lists
    page.execute_script("window.fresh = document.getElementById('list_#{@list.id}').cloneNode(true)")
    source = find("#list_#{@list.id} .handle")
    target = find("#list_#{@last.id} .handle")
    page.driver.browser.action.move_to(source.native).click_and_hold(source.native).pause(duration: 0.1)
        .move_by(0, 5).pause(duration: 0.1).move_to(target.native).pause(duration: 0.1).move_by(10, 0).pause(duration: 0.4).perform
    assert_not_equal before, shown_lists, "the drag never happened, so this proves nothing"
    page.execute_script("document.getElementById('list_#{@list.id}').replaceWith(window.fresh)")
    page.driver.browser.action.release.perform

    assert_eventually(message: "expected #{before}, got #{shown_lists}") { shown_lists == before }
  end

  test "the board is corrected while a card from another board is open over it" do
    fail_a_move_so_only_the_refresh_can_fix_it(before_answer: "history.replaceState(null, '', '#{card_path(cards(:two))}')")

    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}"
  end

  test "a name left in a closed list menu doesn't stop the board being corrected" do
    page.execute_script("document.querySelector('#list_#{@last.id} input[name=\"name\"]').value = 'Sprint 2'")
    fail_a_move_so_only_the_refresh_can_fix_it

    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}"
  end

  test "opening a card doesn't end a drag" do
    hold_requests
    press_on(@second, ".")
    mid_drag(find("#card_#{@first.id}")) do
      page.execute_script(<<~JS)
        window.board = [...document.querySelectorAll('#board_lists > [data-id]')]
        document.dispatchEvent(new CustomEvent("turbo:load", { detail: { url: location.href, timing: {} } }))
        window.held[0].fail()
      JS
      sleep 0.5 # nothing to wait for: the refresh used to replace the board here
      assert page.evaluate_script("window.board.every((list) => list.isConnected)")
    end
  end

  # Each once judged the other out of date and asked again, without end.
  test "two refreshes at once don't keep asking for more" do
    page.execute_script(<<~JS)
      const real = window.fetch
      window.refreshes = 0
      window.fetch = async (...args) => {
        if (String(args[0]).includes("/boards/")) {
          window.refreshes += 1
          await new Promise((resolve) => setTimeout(resolve, 300))
        }
        return real(...args)
      }
    JS
    hold_requests
    press_on(@second, ".")
    page.execute_script("window.held[0].fail()")
    assert_eventually(message: "never refreshed") { page.evaluate_script("window.refreshes") == 1 }
    page.execute_script("window.dispatchEvent(new Event('online'))")

    sleep 2 # long enough for a loop to show
    assert_equal 2, page.evaluate_script("window.refreshes")
  end

  test "an open box between two cards stays where it is when a move is put back" do
    @list.cards.create!(title: "Third card")
    visit board_path(@board)
    hold_requests
    press_on(@first, ".")
    press_on(@second, "n")
    before = children_of(@list)
    go_offline
    page.execute_script("window.held[0].fail()")

    assert_eventually(message: "never put back") { children_of(@list).include?("card_#{@first.id}") }
    assert_equal before, children_of(@list) - ["card_#{@first.id}"]
  end

  test "opening a card while the board refreshes doesn't cancel the refresh" do
    hold_refresh
    fail_a_move_so_only_the_refresh_can_fix_it
    assert_eventually(message: "never refreshed") { page.evaluate_script("!!window.letThrough") }
    page.execute_script("history.replaceState(null, '', location.pathname + '?filter_status=done')")
    page.execute_script("window.letThrough()")

    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}"
  end

  test "a card a teammate adds while the board refreshes isn't lost" do
    hold_refresh
    fail_a_move_so_only_the_refresh_can_fix_it
    assert_eventually(message: "never refreshed") { page.evaluate_script("!!window.letThrough") }
    added = @next.cards.create!(title: "Added by a teammate")
    page.execute_script(<<~JS)
      window.Turbo.renderStreamMessage('<turbo-stream action="append" target="list_#{@next.id}_cards"><template><div data-id="#{added.id}" id="card_#{added.id}">Added by a teammate</div></template></turbo-stream>')
    JS
    assert_text "Added by a teammate"
    page.execute_script("window.letThrough()")

    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}"
    assert_text "Added by a teammate"
  end

  test "the filter still applies after the board refreshes" do
    label = @board.labels.create!(name: "Wanted", color: "red")
    @first.labels << label
    visit board_path(@board, filter_labels: label.id)
    assert_no_text "Second card"
    hold_requests
    press_on(@first, ".")
    page.execute_script("window.fresh = document.querySelector('#list_#{@list.id}_cards'); window.held[0].fail()")

    assert_eventually(message: "never refreshed") { page.evaluate_script("!window.fresh.isConnected") }
    assert_text "First card"
    assert_no_text "Second card"
  end

  test "the board is corrected once typing in it is finished" do
    find("#new_list_form").click_on("Add another list") if has_no_field?("list[name]", wait: 0)
    find_field("list[name]").send_keys "Half typed"
    fail_a_move_so_only_the_refresh_can_fix_it(focus: false)
    assert_field "list[name]", with: "Half typed"
    sleep 0.5 # long enough for a refresh to have wiped it
    assert_field "list[name]", with: "Half typed"

    page.execute_script("const f = document.querySelector('[name=\"list[name]\"]'); f.value = ''; f.blur()")

    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}", wait: 10
  end

  test "a keyboard move during a drag doesn't end the drag" do
    hold_requests
    mid_drag(find("#card_#{@first.id}")) do
      page.driver.browser.action.send_keys(".").perform
      page.execute_script("window.board = [...document.querySelectorAll('#board_lists > [data-id]')]; window.held.forEach(({ fail }) => fail())")
      sleep 0.5 # nothing to wait for: the refresh used to replace the board here
      assert page.evaluate_script("window.held.length > 0 && window.board.every((list) => list.isConnected)")
    end
  end

  test "correcting the board doesn't lose a title being typed" do
    @list.cards.create!(title: "Third card")
    visit board_path(@board)
    hold_requests
    press_on(@second, ".")
    open_gap_composer "Half typed"
    page.execute_script("window.held[0].fail()")

    assert_selector "#list_#{@list.id}_cards #card_#{@second.id}"
    sleep 0.5 # nothing to wait for: the refresh used to take the box with it
    assert_equal "Half typed", find("#list_#{@list.id}_cards textarea").value
  end

  # Sortable's own cleanup never ran, so nothing could be dragged again.
  test "a list removed in the middle of a drag doesn't stop later drags" do
    page.execute_script("window.fresh = document.getElementById('list_#{@list.id}').cloneNode(true)")
    mid_drag(find("#list_#{@list.id} .handle")) do
      page.execute_script("document.getElementById('list_#{@list.id}').replaceWith(window.fresh)")
    end

    # The board refreshes after that, which would take the card from the drag.
    assert_eventually(message: "never refreshed") { page.evaluate_script("!window.fresh.isConnected") }
    drag find("#card_#{@second.id}"), find("#list_#{@last.id}_cards")
    assert_selector "#list_#{@last.id}_cards #card_#{@second.id}"
  end

  test "a card whose move fails while it's being dragged again goes back to where it was saved" do
    before = children_of(@list)
    hold_requests
    press_on(@second, ".")
    assert_selector "#list_#{@next.id}_cards #card_#{@second.id}"

    mid_drag(find("#card_#{@second.id}")) { page.execute_script("window.held[0].fail()") }

    assert_eventually(message: "the card didn't go back: #{children_of(@list)}") { children_of(@list) == before }
  end

  test "a title kept to retry survives a teammate's change, and is added in the same place" do
    hold_requests
    open_gap_composer "Buy milk"
    page.driver.browser.action.send_keys(:enter).perform
    page.execute_script("window.held[0].fail()")
    assert_selector "#list_#{@list.id}_cards textarea:not([readonly])"

    re_render @list
    page.driver.browser.action.send_keys(" and eggs").perform # still has the focus
    assert_equal "Buy milk and eggs", find("#list_#{@list.id}_cards textarea").value

    page.driver.browser.action.send_keys(:enter).perform
    page.execute_script("window.held[1].save()")
    assert_no_selector "#list_#{@list.id}_cards textarea"
  end

  test "asking for a second box goes back to the one with a title in it" do
    @list.cards.create!(title: "Third card")
    visit board_path(@board)
    open_gap_composer "Buy milk"
    page.execute_script("document.activeElement.blur()")
    press_on(@second, "n")

    assert_selector "#list_#{@list.id}_cards textarea", count: 1
    page.driver.browser.action.send_keys(" and eggs").perform
    assert_equal "Buy milk and eggs", find("#list_#{@list.id}_cards textarea").value
  end

  test "typing carries on when a list is re-rendered twice at once" do
    open_gap_composer "Buy milk"
    page.execute_script(<<~JS)
      const list = document.getElementById("list_#{@list.id}")
      window.fresh = list
      const copy = list.cloneNode(true)
      copy.querySelector("textarea").closest("[id$='_cards'] > *").remove()
      const html = `<turbo-stream action="replace" target="${list.id}"><template>${copy.outerHTML}</template></turbo-stream>`
      window.Turbo.renderStreamMessage(html + html)
    JS
    assert_eventually(message: "never re-rendered") { page.evaluate_script("!window.fresh.isConnected") }
    sleep 0.3 # for the second one
    page.driver.browser.action.send_keys(" and eggs").perform

    assert_equal "Buy milk and eggs", find("#list_#{@list.id}_cards textarea").value
  end

  test "another card can be typed while the first is being saved" do
    hold_requests
    open_gap_composer "Buy milk"
    page.driver.browser.action.send_keys(:enter).perform
    page.execute_script("document.activeElement.blur()")
    press_on(@first, "n")
    page.driver.browser.action.send_keys("Buy").perform
    page.execute_script("window.held[0].save()")
    assert_selector "#list_#{@list.id}_cards textarea", count: 1
    page.driver.browser.action.send_keys(" eggs").perform

    assert_equal "Buy eggs", find("#list_#{@list.id}_cards textarea").value
  end

  test "a box left open still works after going away and back" do
    open_gap_composer "Buy milk"
    page.execute_script("window.Turbo.visit('#{boards_path}')")
    assert_no_selector "#board_lists"
    page.go_back
    assert_equal "Buy milk", find("#list_#{@list.id}_cards textarea").value

    find("#list_#{@list.id}_cards [data-role='cancel']").click
    assert_no_selector "#list_#{@list.id}_cards textarea"
  end

  # Share opened before a card's own page had loaded the card, then closed.
  test "a box left open on a card's own page still works after going away and back" do
    visit card_path(@second)
    assert_selector "#card_modal_title_#{@second.id}"
    page.execute_script("document.getElementById('modal').src = '#{share_board_path(@board)}'")
    find("[data-controller~='share'] [aria-label='Close']").click
    assert_no_selector "[data-modal-target='dialog']"

    open_gap_composer "Buy milk"
    page.execute_script("window.Turbo.visit('#{boards_path}')")
    assert_no_selector "#board_lists"
    page.go_back
    assert_equal "Buy milk", find("#list_#{@list.id}_cards textarea").value
    assert_no_selector "[data-modal-target='dialog']"
  end

  test "a box whose card is saved while its list re-renders closes" do
    hold_requests
    open_gap_composer "Buy milk"
    page.driver.browser.action.send_keys(:enter).perform
    re_render @list
    assert_selector "#list_#{@list.id}_cards textarea[readonly]"

    page.execute_script("window.held[0].save()")
    assert_no_selector "#list_#{@list.id}_cards textarea"
  end

  test "correcting the board doesn't lose a title typed in a list since collapsed" do
    find("#list_#{@next.id}_new_card a", text: "Add a card").click
    find("#list_#{@next.id}_new_card textarea").send_keys "Half typed"
    page.execute_script("document.querySelector('#list_#{@next.id} [data-list-collapse-target=\"full\"]').style.display = 'none'")
    fail_a_move_so_only_the_refresh_can_fix_it
    sleep 0.5 # nothing to wait for: the refresh used to take it

    assert_equal "Half typed", page.evaluate_script("document.querySelector('#list_#{@next.id}_new_card textarea')?.value")
  end

  test "the box between two cards is locked while its card is being saved" do
    open_gap_composer "Buy milk"
    hold_requests
    page.driver.browser.action.send_keys(:enter).perform
    box = find("#list_#{@list.id}_cards textarea")
    box.send_keys " and eggs"
    assert_equal "Buy milk", box.value

    page.execute_script("window.held[0].fail()")
    assert_eventually(message: "still locked") { !box.evaluate_script("this.readOnly") }
    box.send_keys " and eggs"
    assert_equal "Buy milk and eggs", box.value
  end

  test "a title added between two cards while offline is kept" do
    open_gap_composer "Typed offline"
    go_offline
    page.driver.browser.action.send_keys(:enter).perform

    sleep 0.5 # nothing to wait for: the failed request used to take the box with it
    assert_equal "Typed offline", find("#list_#{@list.id}_cards textarea").value

    go_online
    find("#list_#{@list.id}_cards [data-role='submit']").click
    assert_no_selector "#list_#{@list.id}_cards textarea"
    assert_equal 1, @list.cards.where(title: "Typed offline").count
  end

  test "pressing Enter twice adds the card between two cards once" do
    open_gap_composer "Only once"
    page.driver.browser.action.send_keys(:enter, :enter).perform

    assert_no_selector "#list_#{@list.id}_cards textarea"
    assert_equal 1, @list.cards.where(title: "Only once").count
  end

  private

  def shown_lists
    page.evaluate_script("[...document.querySelectorAll('#board_lists > [data-id]')].map(el => el.id)")
  end

  def press_on(card, key)
    # The last card moved keeps focus, and a focused card beats a hovered one.
    page.execute_script("document.activeElement?.blur()")
    find("#card_#{card.id}").hover
    page.driver.browser.action.send_keys(key).perform
  end

  # Picks something up, runs the block, then lets go where it was.
  def mid_drag(source)
    page.driver.browser.action.move_to(source.native).click_and_hold(source.native)
        .pause(duration: 0.1).move_by(0, 5).pause(duration: 0.1).move_by(0, 3).pause(duration: 0.1).perform
    yield
    page.driver.browser.action.pause(duration: 0.1).release.perform
  end

  def children_of(list)
    page.evaluate_script("[...document.getElementById('list_#{list.id}_cards').children].map(el => el.id)")
  end

  def open_gap_composer(title)
    press_on(@first, "n")
    find("#list_#{@list.id}_cards textarea").send_keys(title)
  end

  # As the broadcast after a teammate's change does.
  def re_render(list)
    page.execute_script(<<~JS)
      const list = document.getElementById("list_#{list.id}")
      const fresh = list.cloneNode(true)
      fresh.querySelectorAll("textarea").forEach((box) => box.closest("#list_#{list.id}_cards > :not([id])")?.remove())
      window.fresh = list
      window.Turbo.renderStreamMessage(`<turbo-stream action="replace" target="${list.id}"><template>${fresh.outerHTML}</template></turbo-stream>`)
    JS
    assert_eventually(message: "never re-rendered") { page.evaluate_script("!window.fresh.isConnected") }
  end

  # One saved, one not: putting back the old layout would undo the saved one.
  # Nothing here really reaches the server, so there both cards never moved.
  def fail_a_move_so_only_the_refresh_can_fix_it(focus: true, before_answer: "")
    hold_requests
    if focus
      press_on(@first, ".")
      press_on(@second, ".")
    else
      page.execute_script(<<~JS)
        const keys = Stimulus.controllers.find((c) => c.identifier === "keyboard")
        const next = document.getElementById("list_#{@next.id}_cards")
        keys.focusCard = () => {}
        keys.moveToList("#{@first.id}", next, false)
        keys.moveToList("#{@second.id}", next, false)
      JS
    end
    page.execute_script("#{before_answer}; window.held[0].save(); window.held[1].fail()")
  end

  # Holds the board's own refresh back until window.letThrough().
  def hold_refresh
    page.execute_script(<<~JS)
      const real = window.fetch
      let held = false
      window.fetch = async (...args) => {
        const response = await real(...args)
        if (!String(args[0]).includes("/boards/") || held) return response
        held = true
        const body = await response.text()
        await new Promise((resolve) => window.letThrough = resolve)
        return new Response(body, { status: 200 })
      }
    JS
  end

  # request.js sends through window.Turbo.fetch: hold each request until the
  # test says how it ends.
  def hold_requests
    page.execute_script(<<~JS)
      window.held = []
      window.Turbo = { ...window.Turbo, fetch: () => new Promise((resolve, reject) => window.held.push({
        save: () => resolve(new Response(null, { status: 200 })),
        answer: (status) => resolve(new Response(null, { status })),
        fail: () => reject(new TypeError("Failed to fetch"))
      })) }
    JS
  end
end
