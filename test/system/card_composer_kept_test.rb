require "application_system_test_case"

# A teammate's change often re-renders the whole list (a card moved in or out of
# it, or added between two others). The "Add a card" box at the bottom used to
# close with it, losing the title, and the next letters typed ran as shortcuts:
# "c" archives the card under the mouse.
class CardComposerKeptTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @other = @board.lists.create!(name: "Other")
    @card  = @list.cards.create!(title: "Already here")

    sign_in_as users(:one)
    open_box
  end

  BOX = "#list_%s_new_card textarea"

  test "typing carries on while the list is re-rendered" do
    type "Buy mlk"
    type :left, :left
    re_render @list
    type "i"

    assert_equal "Buy milk", box.value
    type :enter
    assert_eventually(message: "never added") { @list.cards.exists?(title: "Buy milk") }
    assert_eventually(message: "no fresh box for the next card") { box.value == "" }
  end

  test "typing carries on when the list is re-rendered twice at once" do
    type "Buy milk"
    re_render @list, times: 2
    type " and eggs"

    assert_equal "Buy milk and eggs", box.value
  end

  # Taken out and put back in, as two separate updates.
  test "typing carries on when the list is moved" do
    type "Buy milk"
    take_out @list
    put_back @list
    assert_selector BOX % @list.id
    type " and eggs"

    assert_equal "Buy milk and eggs", box.value
  end

  test "a box left open doesn't take the focus from another field" do
    type "Buy milk"
    page.execute_script(<<~JS)
      const field = document.createElement("input")
      field.id = "elsewhere"
      document.body.append(field)
      field.focus()
    JS
    re_render @list

    assert_equal "elsewhere", page.evaluate_script("document.activeElement.id")
  end

  test "a card being saved while its list is re-rendered is added once, and the box is ready for the next" do
    hold_next_answer
    type "Buy milk", :enter
    assert_eventually(message: "never saved") { @list.cards.exists?(title: "Buy milk") }
    re_render @list
    assert_equal "Buy milk", box.value
    page.execute_script("window.letThrough()")

    assert_eventually(message: "no fresh box for the next card") { box.value == "" }
    type "Eggs", :enter
    assert_eventually(message: "the next card was never added") { @list.cards.exists?(title: "Eggs") }
    assert_equal 1, @list.cards.where(title: "Buy milk").count
  end

  test "a card that isn't saved while its list is re-rendered can be tried again" do
    hold_next_answer(lose: true)
    type "Buy milk", :enter
    assert_eventually(message: "never saved") { @list.cards.exists?(title: "Buy milk") }
    re_render @list
    page.execute_script("window.letThrough()")
    sleep 0.3 # for the box to hear of it
    type :enter

    assert_eventually(message: "it was never sent again") { box.value == "" }
    assert_equal 1, @list.cards.where(title: "Buy milk").count
  end

  test "a card that isn't saved while its list is being moved says so" do
    hold_next_answer(lose: true)
    type "Buy milk", :enter
    assert_eventually(message: "never saved") { @list.cards.exists?(title: "Buy milk") }
    take_out @list
    page.execute_script("window.letThrough()")
    sleep 0.3 # for the answer to come and go
    put_back @list

    assert_equal "Buy milk", box.value
    assert_selector "[role='alert']", text: "Couldn't add the card. Try again."
  end

  # The answer finds neither the box nor its list on the board.
  test "a card saved while its list is being moved leaves an empty, working box" do
    hold_next_answer
    type "Buy milk", :enter
    assert_eventually(message: "never saved") { @list.cards.exists?(title: "Buy milk") }
    take_out @list
    page.execute_script("window.letThrough()")
    sleep 0.3 # for the answer to come and go
    put_back @list

    assert_equal "", box.value
    2.times do |i| # the same title too: it's a card of its own
      type "Buy milk", :enter
      assert_eventually(message: "card #{i + 2} was never added") { @list.cards.where(title: "Buy milk").count == i + 2 }
      assert_eventually(message: "no fresh box") { box.value == "" }
    end
  end

  test "suggestions still work after the list is re-rendered" do
    users(:one).update!(name: "Ada Lovelace")
    open_box
    type "Fix login @Ad"
    assert_selector "#list_#{@list.id}_new_card li", text: "Ada Lovelace"
    re_render @list
    type :enter

    assert_equal "Fix login @Ada Lovelace ", box.value
  end

  test "the suggestion picked with the arrow keys stays picked" do
    users(:one).update!(name: "Ada Lovelace")
    alan = users(:two)
    alan.update!(name: "Alan Turing")
    @board.members << alan unless @board.members.include?(alan)
    open_box
    type "Fix login @A"
    assert_selector "#list_#{@list.id}_new_card li", count: 2
    names = all("#list_#{@list.id}_new_card li").map(&:text)
    type :down
    re_render @list
    type :enter

    assert_equal "Fix login @#{names.second} ", box.value
  end

  # As on a slow server, which renders the list in between.
  test "typing carries on when a moved list takes a while to come back" do
    type "Buy milk"
    take_out @list
    page.execute_script("const now = performance.now.bind(performance); performance.now = () => now() + 3000")
    put_back @list
    type " and eggs"

    assert_equal "Buy milk and eggs", box.value
  end

  test "a list that comes back leaves a card title being edited alone" do
    type "Buy milk"
    take_out @list
    page.execute_script(<<~JS)
      const field = document.createElement("input")
      field.id = "card_title" // as in the card modal and the quick editor
      document.body.append(field)
      field.focus()
    JS
    put_back @list
    assert_equal "Buy milk", box.value
    sleep 0.2 # for Turbo to restore the focus
    type "x"

    assert_equal "x", find("input#card_title").value
  end

  test "only the card added with Shift+Enter opens" do
    hold_next_answer
    page.driver.browser.action.send_keys("Open me").key_down(:shift).send_keys(:enter).key_up(:shift).perform
    assert_eventually(message: "never saved") { @list.cards.exists?(title: "Open me") }
    take_out @list
    page.execute_script("window.letThrough()")
    sleep 0.3 # for the answer to come and go
    put_back @list
    type "Not me"
    find("#list_#{@list.id}_new_card button[type='submit']").click

    assert_eventually(message: "never added") { @list.cards.exists?(title: "Not me") }
    assert_eventually(message: "the box didn't stay open") { box.value == "" }
    assert_current_path board_path(@board)
  end

  test "the box stays in view in a long list" do
    20.times { |i| @list.cards.create!(title: "Card #{i}") }
    open_box
    type "Buy milk"
    assert in_view?, "it wasn't in view to begin with"
    @list.cards.create!(title: "One more")
    re_render @list

    assert_equal "Buy milk", box.value
    assert in_view?, "the list jumped away from the box"
  end

  test "the focus stays on the button it was on" do
    type "Never mind", :tab, :tab
    assert_equal "Cancel", page.evaluate_script("document.activeElement.ariaLabel")
    re_render @list
    type :enter

    assert_no_selector BOX % @list.id
    assert_not @list.cards.exists?(title: "Never mind")
  end

  test "a list that comes back later doesn't take the focus" do
    type "Buy milk"
    take_out @list
    page.execute_script("const now = performance.now.bind(performance); performance.now = () => now() + 60000") # archived, say, and restored a minute later
    put_back @list

    assert_equal "Buy milk", box.value
    assert_equal "BODY", page.evaluate_script("document.activeElement.tagName")
  end

  test "a box from a board since left isn't put on it when it's opened again" do
    type "Old title"
    take_out @list
    page.execute_script("window.Turbo.visit('#{boards_path}')")
    assert_no_selector "#board_lists"
    page.execute_script("window.Turbo.visit('#{board_path(@board)}', { action: 'replace' })")
    assert_selector "#list_#{@list.id}_new_card a", text: "Add a card"
    re_render @other

    assert_no_selector BOX % @list.id
  end

  test "a closed box stays closed when the list is re-rendered" do
    type "Never mind", :escape
    assert_no_selector BOX % @list.id
    re_render @list

    assert_no_selector BOX % @list.id
    assert_selector "#list_#{@list.id}_new_card a", text: "Add a card"
  end

  test "a card added the usual way still leaves an empty box" do
    type "Buy milk", :enter
    assert_eventually(message: "never added") { @list.cards.exists?(title: "Buy milk") }
    assert_eventually(message: "no fresh box") { box.value == "" }
    assert_selector BOX % @list.id, count: 1
  end

  private

  def box = find(BOX % @list.id)

  def open_box
    visit board_path(@board)
    find("#list_#{@list.id}_new_card a", text: "Add a card").click
    assert_selector "#{BOX % @list.id}:focus"
  end

  def type(*keys) = page.driver.browser.action.send_keys(*keys).perform

  def rendered(list) = { partial: "lists/list", locals: { list: List.find(list.id) } }

  def re_render(list, times: 1)
    in_browser_when_replaced(list) do
      times.times { Turbo::StreamsChannel.broadcast_replace_to(@board, target: "list_#{list.id}", **rendered(list)) }
    end
    sleep 0.2 if times > 1 # for the rest
  end

  def take_out(list)
    Turbo::StreamsChannel.broadcast_remove_to(@board, target: "list_#{list.id}")
    assert_no_selector "#list_#{list.id}"
  end

  def put_back(list)
    Turbo::StreamsChannel.broadcast_before_to(@board, target: "new_list_form", **rendered(list))
    assert_selector "#list_#{list.id}"
  end

  def in_view?
    page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector("#{BOX % @list.id}").getBoundingClientRect()
        const list = document.getElementById("list_#{@list.id}_cards").getBoundingClientRect()
        return box.top >= list.top - 1 && box.bottom <= list.bottom + 1
      })()
    JS
  end

  def in_browser_when_replaced(list)
    page.execute_script("window.before = document.getElementById('list_#{list.id}')")
    yield
    assert_eventually(message: "never re-rendered") do
      page.evaluate_script("!window.before.isConnected && !!document.getElementById('list_#{list.id}')")
    end
  end

  # The server gets it at once; the page hears back at window.letThrough().
  def hold_next_answer(lose: false)
    page.execute_script(<<~JS)
      const real = window.fetch
      let held = false
      window.fetch = async (...args) => {
        const method = (args[1]?.method || "GET").toUpperCase()
        const response = await real(...args)
        if (held || method !== "POST") return response
        held = true
        await new Promise((resolve) => window.letThrough = resolve)
        if (#{lose}) throw new TypeError("Failed to fetch")
        return response
      }
    JS
  end
end
