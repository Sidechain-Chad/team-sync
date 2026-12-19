require "application_system_test_case"

# Trello's card filter, the parts TeamSync didn't have (checked against
# trello.com/shortcuts on 2026-12-18):
#
#   * a Keyword field that narrows cards by title, focused when the filter
#     opens with `f`;
#   * `q` toggles "cards assigned to me";
#   * `x` clears every filter.
#
# Filtering is client-side (board_filter_controller.js), so everything here
# is visible in one session without cable.
class BoardFilterKeywordTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @user  = users(:one)

    @mine  = @list.cards.create!(title: "Write the launch post")
    @mine.members << @user
    @other = @list.cards.create!(title: "Book the venue")

    sign_in_as @user
    visit board_path(@board)
  end

  test "f opens the filter with the keyword field focused, and typing narrows by title" do
    send_board_key "f"

    field = find("input[data-board-filter-target='keyword']")
    assert_equal field, page.active_element

    field.send_keys "LAUNCH"

    assert_text "Write the launch post"
    assert_no_text "Book the venue"
    assert_includes page.current_url, "filter_q=LAUNCH"
  end

  test "a keyword in the URL is re-applied on load" do
    visit board_path(@board, filter_q: "venue")

    assert_text "Book the venue"
    assert_no_text "Write the launch post"
  end

  test "q toggles cards assigned to me, and x clears every filter" do
    send_board_key "q"
    assert_text "Write the launch post"
    assert_no_text "Book the venue"

    send_board_key "q"
    assert_text "Book the venue"

    send_board_key "q"
    assert_no_text "Book the venue"
    send_board_key "x"
    assert_text "Book the venue"
    assert_text "Write the launch post"
    refute_includes page.current_url, "filter_members"
  end

  private

  # Board shortcuts listen on document and ignore keys typed into fields, so
  # send to <body> without focusing anything else first.
  def send_board_key(key)
    page.execute_script("document.activeElement?.blur()")
    page.driver.browser.action.send_keys(key).perform
  end
end
