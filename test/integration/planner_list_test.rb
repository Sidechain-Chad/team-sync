require "test_helper"

# On a phone the planner shows its month as a list: seven columns don't fit.
# Which of the two is on screen is in PlannerListTest under test/system.
class PlannerListOnPhonesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    travel_to Time.zone.local(2026, 5, 13, 9)
    Card.update_all(due_date: nil, start_date: nil)
    @list = boards(:one).lists.create!(name: "Review")
    sign_in users(:one)
  end

  test "it lists the days that have cards, and today" do
    card "Renew domain", due: [5, 20]
    card "Book the venue", due: [5, 6]

    get planner_url

    assert_equal ["Wed 6", "Wed 13 · Today", "Wed 20"], headings
    assert_equal ["Book the venue"], titles_on("2026-05-06")
    assert_equal [], titles_on("2026-05-13")
    assert_select "[data-list-day='2026-05-13']", text: /Nothing planned/
  end

  test "the days before today are folded away, so today comes first" do
    card "Book the venue", due: [5, 6]
    card "Renew domain", due: [5, 20]

    get planner_url

    assert_select "[data-planner-list] details:not([open])", 1 do
      assert_select "summary", text: "Earlier days"
      assert_select "[data-list-day]", 1
      assert_select "[data-list-day='2026-05-06']"
    end
  end

  test "nothing is folded without earlier days, or in a month without today" do
    card "Renew domain", due: [5, 20]

    [planner_url, planner_url(year: 2026, month: 5 + 1), planner_url(year: 2026, month: 5 - 1)].each do |url|
      get url
      assert_select "[data-planner-list] details", 0
    end
  end

  # The calendar also shows a few days of the months beside its own, so today can
  # be on the page of a month that it isn't in.
  test "a month whose calendar only runs into today is listed like any other" do
    travel_to Time.zone.local(2026, 6, 2, 9)
    card "Book the venue", due: [5, 6]

    get planner_url(year: 2026, month: 5)

    assert_select "[data-planner-list] details", 0
    assert_equal ["Wed 6"], headings

    get planner_url(year: 2026, month: 7) # its calendar starts on 28 June

    assert_equal [], headings
    travel_to Time.zone.local(2026, 6, 29, 9)
    get planner_url(year: 2026, month: 7)
    assert_select "[data-planner-list]", text: "Nothing planned in July 2026"
  end

  test "a long card isn't listed only under a today that's outside the month" do
    travel_to Time.zone.local(2026, 6, 2, 9)
    card "Long haul", from: [4, 1], due: [7, 1]

    get planner_url(year: 2026, month: 5)

    assert_equal ["2026-04-26"], days_with("Long haul")
  end

  # The row is cut off at the edge of the screen, so when it's due comes first.
  test "a day's cards say when and where, and come in the order they're due" do
    card "Later", due: [5, 20, 16]
    card "Sooner", due: [5, 20, 10]
    card "Launch brief", from: [5, 18], due: [5, 20]

    get planner_url

    assert_equal ["Launch brief", "Sooner", "Later"], titles_on("2026-05-20")
    place = "#{boards(:one).name} · Review"
    assert_equal ["due · May 18–20 · #{place}", "10:00 AM · #{place}", "4:00 PM · #{place}"],
                 css_select("[data-list-day='2026-05-20'] a p:nth-child(2)").map { |line| line.text.squish }
  end

  # The weeks at each end of the calendar show a few days of the months beside it.
  test "days the calendar shows from the months beside it say which month" do
    card "Last month", due: [4, 27]
    card "Next month", due: [6, 6]
    card "Not in the calendar", due: [6, 7]

    get planner_url

    assert_equal ["Mon Apr 27", "Wed 13 · Today", "Sat Jun 6"], headings
  end

  test "a card that spans days is listed on its first day, today and its last day" do
    card "Launch brief", from: [5, 11], due: [5, 15]

    get planner_url

    assert_equal %w[2026-05-11 2026-05-13 2026-05-15], days_with("Launch brief")
    assert_select "[data-list-day='2026-05-13'] a", text: /in progress/
  end

  test "a card that runs through the whole month is listed on the first day shown" do
    card "Long haul", from: [6, 1], due: [9, 1]

    get planner_url(year: 2026, month: 7)

    assert_equal ["2026-06-28"], days_with("Long haul")
  end

  test "another month doesn't list today, and says so when nothing is planned" do
    get planner_url(year: 2026, month: 9)

    assert_equal [], headings
    assert_select "[data-planner-list]", text: /Nothing planned in September 2026/
  end

  test "it never lists a card from someone else's board" do
    other = users(:two).boards.create!(name: "Private")
    other.lists.create!(name: "Theirs").cards.create!(title: "Secret plan", due_date: Time.zone.local(2026, 5, 20))

    get planner_url

    assert_no_match "Secret plan", response.body
  end

  private

  def card(title, due:, from: nil)
    @list.cards.create!(title: title, due_date: Time.zone.local(2026, *due), start_date: from && Time.zone.local(2026, *from))
  end

  def headings = css_select("[data-planner-list] h2").map { |heading| heading.text.squish }

  def titles_on(day) = css_select("[data-list-day='#{day}'] a p:first-child").map(&:text)

  def days_with(title)
    css_select("[data-list-day]").select { |day| day.text.include?(title) }.map { |day| day["data-list-day"] }
  end
end
