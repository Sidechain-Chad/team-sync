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
    visit board_path(@board)
    verified_interaction("open the board menu", effect: -> { has_button?("Settings") }) do
      find("button[aria-label='Board menu']").click
    end
    click_button "Settings"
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

  private

  # Saves wait to be released, or cancelled.
  def hold_saves
    page.execute_script(<<~JS)
      const real = window.fetch
      window.cancelledSaves = 0
      document.addEventListener("turbo:submit-end", (event) => {
        if (event.detail.success === undefined) setTimeout(() => window.cancelledSaves++)
      })
      const released = new Promise((resolve) => { window.releaseSaves = resolve })
      const held = async (url, options = {}) => {
        if ((options.method || "GET").toUpperCase() !== "GET") {
          await Promise.race([released, new Promise((_, reject) => {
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
