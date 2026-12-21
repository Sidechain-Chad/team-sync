require "application_system_test_case"

# Trello's search (read 2026-12-21): the top-nav dropdown shows matching cards
# as "Board: List" with Advanced search at the bottom; Enter opens the
# Advanced search page, whose chips add Trello's operators to the query.
class SearchTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    @board = @user.boards.create!(name: "Roadmap")
    list = @board.lists.create!(name: "Doing", position: 1)
    @card = list.cards.create!(title: "Wombat migration", position: 1)
    sign_in_as @user
    visit boards_path
  end

  test "typing shows cards as Board: List, Enter opens Advanced search, a chip adds an operator" do
    box = find("input[aria-label=Search]")
    box.click
    box.send_keys "wombat"
    assert_selector "turbo-frame#search_results", text: "Roadmap: Doing"
    assert_selector "turbo-frame#search_results", text: "Advanced search"

    box.send_keys :enter
    assert_selector "h1", text: "Search"
    assert_equal "wombat", find("#search_page_q").value
    assert_selector "[data-search-card]", text: "Wombat migration"

    click_link "Last week"
    assert_selector "a[aria-pressed=true]", text: "Last week"
    assert_equal "wombat edited:week", find("#search_page_q").value
    assert_text "Adding sorting and filtering will only show card results."
    assert_selector "[data-search-card]", text: "Wombat migration"

    click_link "Wombat migration"
    assert_selector "[data-modal-target='dialog']", text: "Wombat migration"
  end
end
