require "test_helper"

class PlannerHelperTest < ActionView::TestCase
  # "No deadline" as a due date in 9999 is millions of days, and spreading the
  # card over them for each day on the page took a minute.
  test "planner_list_days doesn't work through every day a card spans" do
    card = Card.new(id: 1, start_date: Time.zone.local(2026, 5, 1), due_date: Time.zone.local(9999, 12, 31))
    def card.planner_days = raise("worked through every day")
    days = (Date.new(2026, 6, 28)..Date.new(2026, 8, 1)).to_a

    travel_to Time.zone.local(2026, 5, 13) do
      listed = planner_list_days(days, days.index_with { [card] }, Date.new(2026, 7, 1))
      assert_equal [[days.first, [card]]], listed
    end
  end
end
