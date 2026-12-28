require "application_system_test_case"

# When a card couldn't be added, the box at the bottom of a list turned into
# "Content missing" and lost the title, and the box between two cards said
# nothing. Both now keep the title and say so.
class CardNotAddedTest < ApplicationSystemTestCase
  MESSAGE = "Couldn't add the card. Try again."
  BOXES = [:open_box_at_bottom, :open_box_between_cards].freeze

  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @first = @list.cards.create!(title: "First card")
    @list.cards.create!(title: "Second card")

    sign_in_as users(:one)
    visit board_path(@board)
  end

  teardown { go_online }

  BOXES.each do |open_box|
    where = open_box.to_s.delete_prefix("open_")

    test "#{where}: a server error keeps the title and says so, and trying again adds the card" do
      send(open_box)
      answer_next_with_error_page
      type "Buy milk", :enter

      assert_not_added "Buy milk"
      type :enter
      assert_eventually(message: "never added") { @list.cards.where(title: "Buy milk").count == 1 }
      assert_no_text MESSAGE
    end

    test "#{where}: a lost connection keeps the title and says so" do
      send(open_box)
      type "Buy milk"
      go_offline
      type :enter

      assert_not_added "Buy milk"
    end

    # The answer is the sign-in page, which looks like success.
    test "#{where}: having been signed out keeps the title and says so" do
      send(open_box)
      type "Buy milk"
      page.driver.browser.execute_cdp("Network.clearBrowserCookies")
      type :enter

      assert_not_added "Buy milk"
      assert_not @list.cards.exists?(title: "Buy milk")
    end

    # Letters typed anywhere else run as shortcuts: "c" archives a card. The
    # button is disabled while the card is sent, so it only keeps the focus if
    # the answer is quick.
    { "quick" => 0, "slow" => 400 }.each do |speed, delay|
      test "#{where}: after clicking Add card and a #{speed} answer, typing goes on in the box" do
        send(open_box)
        answer_next_with_error_page(after: delay)
        type "Buy milk"
        find("#list_#{@list.id}_cards button", text: "Add card").click

        assert_not_added "Buy milk"
        type " and eggs"
        assert_equal "Buy milk and eggs", find("#list_#{@list.id}_cards textarea").value
      end
    end

    test "#{where}: the message goes while trying again" do
      send(open_box)
      answer_next_with_error_page
      type "Buy milk", :enter
      assert_not_added "Buy milk"

      page.execute_script("window.fetch = () => new Promise(() => {}); window.Turbo = { ...window.Turbo, fetch: window.fetch }")
      type :enter
      assert_no_text MESSAGE
    end
  end

  test "a card that failed with Shift+Enter doesn't open when it's added with the button" do
    open_box_at_bottom
    answer_next_with_error_page
    type "Buy milk"
    page.driver.browser.action.key_down(:shift).send_keys(:enter).key_up(:shift).perform
    assert_not_added "Buy milk"
    find("#list_#{@list.id}_new_card button", text: "Add card").click

    assert_eventually(message: "never added") { @list.cards.exists?(title: "Buy milk") }
    assert_eventually(message: "no empty box for the next card") do
      page.evaluate_script("document.querySelector('#list_#{@list.id}_new_card textarea')?.value") == ""
    end
    assert_current_path board_path(@board)
  end

  private

  def assert_not_added(title)
    assert_selector "[role='alert']", text: MESSAGE, count: 1
    assert_no_text "Content missing"
    box = find("#list_#{@list.id}_cards textarea")
    assert_equal title, box.value
    assert_not box.evaluate_script("this.readOnly"), "the title can't be changed"
    assert box.evaluate_script("this === document.activeElement"), "the box lost the focus"
  end

  # What the live site sends when something breaks. The tests' own server
  # raises instead.
  def answer_next_with_error_page(after: 0)
    page.execute_script(<<~JS, Rails.public_path.join("500.html").read)
      const errorPage = arguments[0]
      const real = window.fetch
      let answered = false
      const failing = async (...args) => {
        const method = (args[1]?.method || args[0]?.method || "GET").toUpperCase()
        if (answered || method !== "POST") return real(...args)
        answered = true
        await new Promise((resolve) => setTimeout(resolve, #{after}))
        return new Response(errorPage, { status: 500, headers: { "Content-Type": "text/html; charset=utf-8" } })
      }
      window.fetch = failing
      window.Turbo = { ...window.Turbo, fetch: failing }
    JS
  end

  def open_box_between_cards
    page.execute_script("document.querySelector('#card_#{@first.id} [data-filter-due]').focus()")
    type "n"
    assert_selector "#list_#{@list.id}_cards > [data-role='composer'] textarea:focus"
  end

  def open_box_at_bottom
    find("#list_#{@list.id}_new_card a", text: "Add a card").click
    assert_selector "#list_#{@list.id}_new_card textarea:focus"
  end

  def type(*keys) = page.driver.browser.action.send_keys(*keys).perform
end
