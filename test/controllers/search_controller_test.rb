require "test_helper"

class SearchControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @board = boards(:one)
    @card = cards(:one)
    sign_in @user
  end

  test "the quick search dropdown answers inside its frame" do
    get quick_search_url
    assert_response :success
    assert_select "turbo-frame#search_results"
  end

  # --- closed boards are unsearchable, and so are their cards ---
  #
  # Search is the most direct way a hidden board would leak back into view: by
  # name, or via any card on it. Both sides go through open_boards/open_cards.

  # The results partial wraps the matched term in <mark>, so the full name/title
  # is never a contiguous string in the body. These assert on the un-highlighted
  # tail word instead, which is present or absent as a whole either way.
  test "a closed board is absent from board search results" do
    board = @user.boards.create!(name: "Zubrowka Distinctive Board")

    get quick_search_url(q: "Zubrowka")
    assert_response :success
    assert_match "Distinctive Board", response.body

    board.close!
    get quick_search_url(q: "Zubrowka")

    assert_response :success
    assert_no_match(/Distinctive Board/, response.body)
  end

  test "a card on a closed board is absent from card search results" do
    board = @user.boards.create!(name: "Quixotic Holder Board")
    list = board.lists.create!(name: "L", position: 1)
    card = list.cards.create!(title: "Zaphodica Findable Card", position: 1)
    assert card.persisted?

    get quick_search_url(q: "Zaphodica")
    assert_response :success
    assert_match "Findable Card", response.body

    board.close!
    get quick_search_url(q: "Zaphodica")

    assert_response :success
    assert_no_match(/Findable Card/, response.body)
  end

  test "a closed board is absent from the blank-query recent boards list" do
    board = @user.boards.create!(name: "Yggdrasil Recent Board")

    # The blank-query branch isn't highlighted, so the full name matches here.
    get quick_search_url(q: "")
    assert_response :success
    assert_match board.name, response.body

    board.close!
    get quick_search_url(q: "")

    assert_response :success
    assert_no_match(/Yggdrasil Recent Board/, response.body)
  end

  test "should get search results for boards" do
    get quick_search_url(q: @board.name)
    assert_response :success
    assert_select "turbo-frame#search_results"
    assert_match @board.name, response.body
  end

  test "should get search results for cards" do
    get quick_search_url(q: @card.title)
    assert_response :success
    assert_select "turbo-frame#search_results"
    assert_match @card.title, response.body
  end

  test "should return no results message" do
    get quick_search_url(q: "NonExistentThing123456789")
    assert_response :success
    assert_match "No matches for", response.body
  end

  test "should not return a board the user has no access to" do
    other_board = boards(:two)
    other_board.update!(name: "Unique Foreign Board For Search 99")

    get quick_search_url(q: "Unique Foreign Board For Search 99")

    assert_response :success
    # Confirms zero results — the board exists with this exact name, so a
    # hit here would mean the scope leaked, not that pg_search missed it.
    assert_match "No matches for", response.body
  end

  test "should not return a card the user has no access to" do
    other_card = cards(:two)
    other_card.update!(title: "Unique Foreign Card For Search 99")

    get quick_search_url(q: "Unique Foreign Card For Search 99")

    assert_response :success
    assert_match "No matches for", response.body
  end

  # --- the quick dropdown, held to Trello's (2026-12-21) ---

  test "the dropdown's recent boards are the boards you last viewed, each with its own cover" do
    viewed = @user.boards.create!(name: "Just Looked At")
    @user.boards.create!(name: "Never Opened")
    get board_url(viewed)

    get quick_search_url(q: "")

    assert_select "[data-search-recent] a[href=?]", board_path(viewed)
    assert_no_match "Never Opened", response.body
    assert_select "[data-search-recent] a[href=?] .board-cover-gradient", board_path(viewed)
  end

  test "dropdown card results read Board: List, and Advanced search carries the query" do
    board = @user.boards.create!(name: "Roadmap")
    board.lists.create!(name: "Doing", position: 1).cards.create!(title: "Wombat migration", position: 1)

    get quick_search_url(q: "wombat")

    assert_select "a", text: /Wombat migration\s+Roadmap: Doing/
    assert_select "a[href=?]", search_path(q: "wombat"), text: /Advanced search/
  end

  # --- the Advanced search page ---

  test "the search page shows card results with Board: List, a description snippet and Updated" do
    board = @user.boards.create!(name: "Roadmap")
    list = board.lists.create!(name: "Doing", position: 1)
    list.cards.create!(title: "Wombat migration", position: 1, description: "<p>Move the <strong>wombats</strong> north.</p>", completed: true)

    get search_url(q: "wombat")

    assert_response :success
    assert_select "h1", "Search"
    assert_select "input[name=q][value=wombat]"
    assert_select "[data-search-card]", 1 do
      assert_select "a[href=?]", card_path(Card.find_by!(title: "Wombat migration")), text: /Wombat migration/
      assert_select "*", text: /Roadmap: Doing/
      assert_select "*", text: "Move the wombats north."
      assert_select "*", text: /Updated .* ago/
      assert_select "[aria-label=Complete]"
    end
  end

  test "the search page lists matching boards only while no operators are in play" do
    @user.boards.create!(name: "Wombat Board")

    get search_url(q: "wombat")
    assert_select "[data-search-board]", text: /Wombat Board/

    get search_url(q: "wombat is:starred")
    assert_select "[data-search-board]", 0
    assert_match "Adding sorting and filtering will only show card results.", response.body
  end

  test "sidebar chips toggle Trello's operators in the query" do
    get search_url(q: "wombat")

    assert_select "a[href=?]", search_path(q: "wombat sort:edited"), text: "By last updated"
    assert_select "a[href=?]", search_path(q: "wombat edited:week"), text: "Last week"
    assert_select "a[href=?]", search_path(q: "wombat is:starred"), text: "Only include results from Starred Boards"

    get search_url(q: "wombat edited:week")
    assert_select "a[href=?][aria-pressed=true]", search_path(q: "wombat"), text: "Last week"
    assert_select "a[href=?]", search_path(q: "wombat edited:month"), text: "Last month"
    assert_select "a[href=?]", search_path(q: "wombat"), text: "Clear all filters"
  end

  test "picking a board from Find a board adds a board: operator" do
    get search_url(q: "wombat", add: 'board:"Big Plans"')
    assert_redirected_to search_path(q: 'wombat board:"Big Plans"')
  end

  test "the search page never shows cards from boards the user can't reach or has closed" do
    other_card = cards(:two)
    other_card.update!(title: "Foreign wombat card")
    closed = @user.boards.create!(name: "Closed")
    closed.lists.create!(name: "L", position: 1).cards.create!(title: "Closed wombat card", position: 1)
    closed.close!

    get search_url(q: "wombat")

    assert_no_match "Foreign wombat card", response.body
    assert_no_match "Closed wombat card", response.body
    assert_match "We couldn't find anything matching that search", response.body
  end

  test "the search page with no query shows the empty search box and no results" do
    get search_url

    assert_response :success
    assert_select "input[name=q]"
    assert_select "[data-search-card]", 0
  end

  test "a description preview keeps words in separate blocks apart" do
    @card.update!(title: "Previewed", description: "<p>Call the venue</p><ul><li>Book the band</li></ul>One<br>two")
    get search_url(q: "Previewed")
    assert_match "Call the venue Book the band One two", response.body
  end

  # Without its quotes a phrase is separate words, which find other cards.
  test "Clear all filters keeps a quoted phrase quoted" do
    get search_url(q: '"launch plan" name:"big one" draft is:complete board:"My board"')
    assert_select "a", text: "Clear all filters" do |links|
      query = Rack::Utils.parse_query(URI(links.first["href"]).query)["q"]
      assert_equal '"launch plan" "big one" draft', query
    end
  end
end
