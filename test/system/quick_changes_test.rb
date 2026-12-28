require "application_system_test_case"

# Changes shown before the server has answered, made again before it has. Turbo
# cancels the first save when the same form is sent again: that isn't a failure,
# so nothing may be put back for it.
class QuickChangesTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card = lists(:one).cards.create!(title: "Party")
    sign_in_as users(:one)
  end

  test "two board settings switched one after the other both stay switched" do
    open_settings
    hold_saves

    uncheck "board[show_complete_status]"
    uncheck "board[card_covers]"
    wait_for_cancelled_save

    assert_unchecked_field "board[show_complete_status]"
    assert_unchecked_field "board[card_covers]"
    release_saves
    assert_eventually(message: "never saved") do
      @board.reload
      !@board.show_complete_status && !@board.card_covers
    end
  end

  test "a checklist item ticked, unticked and ticked stays ticked" do
    item = @card.checklists.create!(title: "Shopping").checklist_items.create!(content: "Milk")
    visit card_path(@card)
    box = find("#checklist_item_#{item.id} input[type=checkbox]")
    hold_saves

    3.times { box.click }
    wait_for_cancelled_save(count: 2)

    assert box.checked?, "it went back to unticked"
    release_saves
    assert_eventually(message: "never saved") { item.reload.completed? }
  end

  # A cancelled save may or may not have been carried out, so once the next one
  # fails nobody knows what to show for it. Whatever is shown isn't sent again.
  { "was carried out" => true, "wasn't carried out" => false }.each do |what, carried_out|
    test "after a failed save, the next one leaves alone a cancelled one that #{what}" do
      open_settings
      hold_saves
      uncheck "board[show_complete_status]"
      uncheck "board[card_covers]"
      wait_for_cancelled_save
      @board.update!(show_complete_status: false) if carried_out
      page.execute_script("window.failSaves()")
      assert_checked_field "board[card_covers]"
      assert_checked_field "board[show_complete_status]"

      uncheck "board[card_covers]"
      release_saves

      assert_eventually(message: "never saved") { !@board.reload.card_covers }
      assert_equal !carried_out, @board.show_complete_status
    end
  end

  test "switching a board setting leaves alone one that somebody else has switched" do
    open_settings
    @board.update!(card_covers: false)

    uncheck "board[show_complete_status]"

    assert_eventually(message: "never saved") { !@board.reload.show_complete_status }
    assert_not @board.card_covers, "the other person's change was undone"
  end

  test "a checklist item ticked and unticked, neither saved, is left unticked" do
    item = @card.checklists.create!(title: "Shopping").checklist_items.create!(content: "Milk")
    visit card_path(@card)
    box = find("#checklist_item_#{item.id} input[type=checkbox]")
    hold_saves

    2.times { box.click }
    wait_for_cancelled_save
    page.execute_script("window.failSaves()")
    sleep 0.3

    assert_not box.checked?
  end

  # A saved label normally comes back with a fresh card. With live updates down
  # too, what the board filter goes by is only ever what these keys leave.
  # Each is a press of the label's key, in order: whether it's saved, and when.
  { "the first fails after the second is saved"  => [[false, 600], [true, 0], false],
    "the second fails after the first is saved"  => [[true, 0], [false, 600], true],
    "the second fails before the first is saved" => [[true, 600], [false, 0], true],
    "neither is saved"                           => [[false, 0], [false, 600], false],
    "both are saved, the first one later"        => [[true, 600], [true, 0], false] }.each do |what, (first, second, labelled)|
    test "a label's key pressed twice without live updates: #{what}" do
      label = @board.labels.find_or_create_by!(color: "green")
      visit board_path(@board)
      page.execute_script("document.querySelectorAll('turbo-cable-stream-source').forEach((source) => source.remove())")
      find("#card_#{@card.id}").hover
      answer_saves_with first, second

      2.times { page.driver.browser.action.send_keys("1").perform }
      assert_eventually(message: "not all answered") { page.evaluate_script("window.answered") == 2 }
      sleep 0.2

      labels = find("#card_#{@card.id} [data-filter-labels]")["data-filter-labels"].split
      assert_equal labelled, labels.include?(label.id.to_s)
    end
  end

  private

  def open_settings
    visit board_path(@board)
    verified_interaction("open the board menu", effect: -> { has_button?("Settings") }) do
      find("button[aria-label='Board menu']").click
    end
    click_button "Settings"
  end

  def answer_saves_with(*answers)
    page.execute_script(<<~JS, answers)
      const answers = arguments[0]
      const real = window.fetch
      window.answered = 0
      const scripted = async (url, options = {}) => {
        if ((options.method || "GET").toUpperCase() === "GET") return real(url, options)
        const [saved, after] = answers.shift()
        await new Promise((resolve) => setTimeout(resolve, after))
        setTimeout(() => window.answered++)
        if (!saved) throw new TypeError("Failed to fetch")
        return new Response("", { status: 200, headers: { "Content-Type": "text/vnd.turbo-stream.html" } })
      }
      window.fetch = scripted
      window.Turbo = { ...window.Turbo, fetch: scripted }
    JS
  end

  # Saves wait to be released, failed (just the ones waiting) or cancelled.
  def hold_saves
    page.execute_script(<<~JS)
      const real = window.fetch
      window.cancelledSaves = 0
      document.addEventListener("turbo:submit-end", (event) => {
        if (event.detail.success === undefined) setTimeout(() => window.cancelledSaves++)
      })
      let answer
      const hold = () => {
        answer = new Promise((resolve, reject) => {
          window.releaseSaves = resolve
          window.failSaves = () => { reject(new TypeError("Failed to fetch")); hold() }
        })
      }
      hold()
      const held = async (url, options = {}) => {
        if ((options.method || "GET").toUpperCase() !== "GET") {
          await Promise.race([answer, new Promise((_, reject) => {
            options.signal?.addEventListener("abort", () => reject(new DOMException("Aborted", "AbortError")))
          })])
        }
        return real(url, options)
      }
      window.fetch = held
      window.Turbo = { ...window.Turbo, fetch: held }
    JS
  end

  def release_saves = page.execute_script("window.releaseSaves()")

  def wait_for_cancelled_save(count: 1)
    assert_eventually(message: "no save was cancelled") { page.evaluate_script("window.cancelledSaves") >= count }
  end
end
