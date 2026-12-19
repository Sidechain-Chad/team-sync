require "application_system_test_case"

# Today's date badge (h-5) is taller than a plain date number (text-xs, a 16px
# line box). While the date row sized to its content, that made the row 4px
# taller in today's cell only and pushed every lane below it down, so a bar
# spanning the week stepped down in today's column. The bars' classes were
# identical throughout, which is why an earlier class comparison found nothing:
# this has to be measured.
#
# Visits and measures only — no interaction, so the suite's silent-no-op click
# flake doesn't apply.
class PlannerTodayAlignmentTest < ApplicationSystemTestCase
  test "the first lane sits at the same offset in today's cell as in the rest of its week" do
    today = Date.current
    week = today.beginning_of_week(:sunday)..today.end_of_week(:sunday)
    cards(:one).update!(start_date: week.first.beginning_of_day + 9.hours,
                        due_date: week.last.beginning_of_day + 17.hours)

    sign_in_as(users(:one))
    visit "/planner"
    assert_selector "[data-day='#{today.iso8601}'] [data-planner-lane='0']"

    offsets = evaluate_script(<<~JS)
      Object.fromEntries(#{week.map(&:iso8601).to_json}.map((day) => {
        const cell = document.querySelector(`[data-day="${day}"]`)
        const lane = cell.querySelector("[data-planner-lane='0']")
        return [day, Math.round(lane.getBoundingClientRect().top - cell.getBoundingClientRect().top)]
      }))
    JS

    assert_equal 1, offsets.values.uniq.size,
                 "first-lane top offset differs across today's week row (today is #{today.iso8601}): #{offsets.inspect}"
  end
end
