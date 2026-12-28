require "application_system_test_case"

# The calendar's seven columns were a few letters wide each on a phone.
class PlannerListTest < ApplicationSystemTestCase
  setup do
    @card = lists(:one).cards.create!(title: "Send the invitations to everybody on the list", due_date: Date.current.noon)
    sign_in_as users(:one)
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "")
  end

  test "a phone shows the month as a list, and nothing runs off the side" do
    on_a_phone
    visit planner_path

    assert_selector "[data-planner-list] h2", text: "Today"
    assert_no_selector "[data-day]"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, 375

    within("[data-planner-list]") { click_link @card.title }
    assert_selector "[role=dialog]", text: @card.title
  end

  test "on a phone the days before today open with a tap" do
    travel_to Time.current.change(day: 15, hour: 9) # so that yesterday is on the page
    lists(:one).cards.create!(title: "Long gone", due_date: Date.current.yesterday.noon)
    on_a_phone
    visit planner_path

    assert_no_text "Long gone"
    find("summary", text: "Earlier days").click
    assert_text "Long gone"
  end

  test "on a phone the month and the Calendar and Map buttons each fit on one line" do
    boards(:one).update!(name: "Quarterly planning")
    visit board_path(boards(:one)) # so the planner links back to it
    on_a_phone

    [planner_path, planner_map_path].each do |path|
      visit path
      assert_link "Quarterly planning"
      [find("h1"), find_link("Calendar", exact: true), find_link("Map", exact: true)].each do |element|
        assert_equal 1, lines_in(element), "#{element.text} on #{path}"
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, 375
    end
  end

  test "a phone on its side has the list too, and a tablet the calendar" do
    visit planner_path

    screen 700
    assert_selector "[data-planner-list]"
    assert_no_selector "[data-day]"

    screen 768
    assert_selector "[data-day]", minimum: 28
    assert_no_selector "[data-planner-list]"
  end

  # Paper is narrower than a tablet.
  test "the calendar is what's printed" do
    visit planner_path
    screen 700
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "print")

    assert_selector "[data-day]", minimum: 28
    assert_no_selector "[data-planner-list]"
  end

  private

  def lines_in(element)
    element.evaluate_script(<<~JS)
      (() => {
        const range = document.createRange()
        range.selectNodeContents(this)
        const bottoms = [...range.getClientRects()].filter((box) => box.width).map((box) => box.bottom).sort((a, b) => a - b)
        return bottoms.filter((bottom, i) => i === 0 || bottom - bottoms[i - 1] > 8).length
      })()
    JS
  end

  def on_a_phone = screen(375)

  def screen(width)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 800, deviceScaleFactor: 1, mobile: true)
  end
end
