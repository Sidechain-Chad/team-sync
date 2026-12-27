require "application_system_test_case"

# The month grid was fixed at six equal rows (grid-rows-6) from when it always
# showed 42 days, but it now ends on the month's last week: a five-week month
# left an empty sixth row, as tall as the others, showing the grid-line fill
# as a grey band below the last week (two rows for a four-week February).
#
# Visits and measures only, so the suite's silent-no-op click flake doesn't
# apply.
class PlannerGridRowsTest < ApplicationSystemTestCase
  # 2026: February starts on a Sunday (4 weeks), December spans 5, August 6.
  MONTHS = { [2026, 2] => 4, [2026, 12] => 5, [2026, 8] => 6 }.freeze

  test "the grid has one equal-height row per week, with nothing below the last" do
    sign_in_as(users(:one))

    MONTHS.each do |(year, month), weeks|
      visit "/planner?year=#{year}&month=#{month}"
      assert_selector "[data-day]", count: weeks * 7

      layout = evaluate_script(<<~JS)
        (() => {
          const cells = [...document.querySelectorAll("[data-day]")]
          const grid = cells[0].parentElement
          return {
            below: Math.round(grid.getBoundingClientRect().bottom - cells.at(-1).getBoundingClientRect().bottom),
            heights: [...new Set(cells.map((c) => Math.round(c.getBoundingClientRect().height)))]
          }
        })()
      JS

      assert_operator layout["below"], :<=, 1,
                      "#{year}-#{month}: #{layout['below']}px of empty grid below the last week"
      assert_equal 1, layout["heights"].size, "#{year}-#{month}: rows differ in height #{layout['heights']}"
    end
  end
end
