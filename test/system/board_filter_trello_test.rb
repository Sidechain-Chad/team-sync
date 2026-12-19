require "application_system_test_case"

# The rest of Trello's card filter:
#
#   * Card status: Marked as complete / Not marked as complete, for any card
#     (not only those with a due date);
#   * Due date: No dates, Overdue, Due in the next day / week / month, worked
#     out in the browser so a page left open doesn't go stale;
#   * Any match / Exact match: with Exact, a card must have every chosen
#     label and member, and meet every other active filter.
class BoardFilterTrelloTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @user  = users(:one)

    @done     = @list.cards.create!(title: "Finished thing", completed: true)
    @week     = @list.cards.create!(title: "Due in three days", due_date: 3.days.from_now)
    @month    = @list.cards.create!(title: "Due in twenty days", due_date: 20.days.from_now)
    @overdue  = @list.cards.create!(title: "Already late", due_date: 2.days.ago)

    @red  = @board.labels.create!(name: "Red one", color: "red")
    @blue = @board.labels.create!(name: "Blue one", color: "blue")
    @both = @list.cards.create!(title: "Has both labels")
    @both.labels << [@red, @blue]
    @only_red = @list.cards.create!(title: "Has only red")
    @only_red.labels << @red

    sign_in_as @user
    visit board_path(@board)
    verified_interaction("open the filter", effect: -> { has_text?(/card status/i) }) do
      find("button[aria-label='Filter cards']").click
    end
  end

  test "Marked as complete and Not marked as complete" do
    check "Marked as complete"
    assert_text "Finished thing"
    assert_no_text "Due in three days"

    uncheck "Marked as complete"
    check "Not marked as complete"
    assert_text "Due in three days"
    assert_no_text "Finished thing"
  end

  test "Due in the next week and month are ranges from now" do
    check "Due in the next week"
    assert_text "Due in three days"
    assert_no_text "Due in twenty days"
    assert_no_text "Already late"

    check "Due in the next month"
    assert_text "Due in twenty days"
  end

  test "Exact match needs every chosen label" do
    find("input[data-category='label'][value='#{@red.id}']").check
    find("input[data-category='label'][value='#{@blue.id}']").check
    assert_text "Has both labels"
    assert_text "Has only red"

    select "Exact match", from: "Match"
    assert_text "Has both labels"
    assert_no_text "Has only red"
    assert_includes page.current_url, "filter_match=all"
  end
end
