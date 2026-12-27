require "application_system_test_case"

# A card can be saved although its answer never arrives, when the connection
# drops at that moment. The add-card box keeps the title, and adding it again
# used to make a second card.
class CardSentTwiceTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @first = @list.cards.create!(title: "First card")
    @list.cards.create!(title: "Second card")

    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "adding a card again from the box between two cards doesn't add it twice" do
    lose_next_answer
    open_box_between_cards
    type "Buy milk", :enter
    assert_saved_but_still_in_box "Buy milk"

    type :enter
    assert_no_selector "#list_#{@list.id}_cards > [data-role='composer']"
    assert_selector "#list_#{@list.id}_cards > [data-id]", text: "Buy milk", count: 1
    assert_equal 1, @list.cards.where(title: "Buy milk").count
  end

  test "adding a card again from the box at the bottom doesn't add it twice" do
    lose_next_answer
    open_box_at_bottom
    type "Buy milk", :enter
    assert_saved_but_still_in_box "Buy milk"

    type :enter
    assert_selector "#list_#{@list.id}_cards > [data-id]", text: "Buy milk", count: 1
    # Ready for the next card, as after any other. (The card may have shown
    # already, from the first time, so this waits for the answer.)
    assert_eventually(message: "the box never emptied") { find("#list_#{@list.id}_new_card textarea").value == "" }
    assert_equal 1, @list.cards.where(title: "Buy milk").count
  end

  # Or the change to the title would be lost.
  test "a title changed before adding it again is a card of its own" do
    [:open_box_between_cards, :open_box_at_bottom].each do |open_box|
      visit board_path(@board)
      lose_next_answer
      send(open_box)
      type "Buy milk", :enter
      assert_saved_but_still_in_box "Buy milk"

      type " and eggs", :enter
      assert_eventually(message: "#{open_box}: the changed title was lost") { @list.cards.exists?(title: "Buy milk and eggs") }
      @list.cards.where("title LIKE 'Buy milk%'").destroy_all
    end
  end

  test "the same title can be added twice on purpose" do
    open_box_at_bottom
    2.times do |i|
      type "Standup", :enter
      assert_eventually(message: "card #{i + 1} was never added") { @list.cards.where(title: "Standup").count == i + 1 }
      assert_eventually(message: "the box never emptied") { find("#list_#{@list.id}_new_card textarea").value == "" }
    end
  end

  private

  # The server gets the next card and saves it; the page never hears back.
  def lose_next_answer
    page.execute_script(<<~JS)
      const real = window.fetch
      window.lost = false
      const lossy = async (...args) => {
        const method = (args[1]?.method || args[0]?.method || "GET").toUpperCase()
        const response = await real(...args)
        if (window.lost || method !== "POST") return response
        window.lost = true
        throw new TypeError("Failed to fetch")
      }
      window.fetch = lossy
      window.Turbo = { ...window.Turbo, fetch: lossy }
    JS
  end

  def open_box_between_cards
    page.execute_script("document.querySelector('#card_#{@first.id} [data-filter-due]').focus()")
    type "n"
    assert_selector "#list_#{@list.id}_cards > [data-role='composer'] textarea"
  end

  def open_box_at_bottom
    find("#list_#{@list.id}_new_card a", text: "Add a card").click
    assert_selector "#list_#{@list.id}_new_card textarea:focus"
  end

  def type(*keys) = page.driver.browser.action.send_keys(*keys).perform

  def assert_saved_but_still_in_box(title)
    assert_eventually(message: "never saved") { @list.cards.exists?(title: title) }
    assert_eventually(message: "the answer was never lost") { page.evaluate_script("window.lost") }
    box = find("#list_#{@list.id}_cards textarea:not([readonly])")
    assert_equal title, box.value
  end
end
