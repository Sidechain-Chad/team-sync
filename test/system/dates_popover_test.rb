require "application_system_test_case"

# The Dates popover, held to Trello (trello.com, 2026-12-18): a month
# calendar is shown straight away for picking the due date; Start date is a
# checkbox that enables its field (unticking it clears the start date); Save
# and Remove.
class DatesPopoverTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Needs dates")

    sign_in_as users(:one)
    visit card_path(@card)
  end

  test "the calendar is open straight away and picking a day sets the due date" do
    open_dates

    within(dates_menu) do
      assert_selector ".flatpickr-calendar.inline"
      day = find(".flatpickr-day:not(.prevMonthDay):not(.nextMonthDay)", text: /\A15\z/, match: :first)
      day.click
      click_button "Save"
    end

    assert_eventually(message: "due date never saved") { @card.reload.due_date&.day == 15 }
  end

  test "Start date is a checkbox; unticking it clears the start date" do
    @card.update!(due_date: 3.days.from_now.change(hour: 9), start_date: 1.day.from_now.change(hour: 9))
    visit card_path(@card)
    open_dates

    within(dates_menu) do
      toggle = find("input[type='checkbox'][aria-label='Start date']")
      assert toggle.checked?
      toggle.uncheck
      click_button "Save"
    end

    assert_eventually(message: "start date never cleared") { @card.reload.start_date.nil? }
    assert @card.due_date.present?
  end

  test "Set due date reminder is saved with the dates" do
    @card.update!(due_date: 3.days.from_now.change(hour: 9))
    visit card_path(@card)
    open_dates

    within(dates_menu) do
      assert_select "Set due date reminder", selected: "1 day before"
      select "2 hours before", from: "Set due date reminder"
      click_button "Save"
    end

    assert_eventually(message: "reminder never saved") { @card.reload.due_reminder_minutes == 120 }
  end

  private

  def open_dates
    find("button[aria-label='Set due date']").click
    assert_selector "h3", text: "Dates"
  end

  def dates_menu
    find("button[aria-label='Set due date']").ancestor("[data-controller~='dropdown']").find("[data-dropdown-target='menu']")
  end
end
