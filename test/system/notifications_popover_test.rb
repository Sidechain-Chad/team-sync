require "application_system_test_case"

# Trello's notifications popover shows only unread notifications by default,
# with an "Only show unread" switch to see the rest.
class NotificationsPopoverTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    card = cards(:one)
    @unread = Notification.create!(recipient: @user, actor: users(:two), notifiable: card, action: "added_to_card")
    @read = Notification.create!(recipient: @user, actor: users(:two), notifiable: card, action: "comment", read_at: 1.hour.ago)

    sign_in_as @user
    visit boards_path
    page.execute_script("localStorage.removeItem('teamsync:notifications-unread-only')")
    visit boards_path
  end

  test "only unread notifications show until the switch is turned off" do
    find("button[aria-label*='Notifications']", match: :first).click

    within("#notifications_list") do
      assert_selector "[data-notification-read='false']"
      assert_no_selector "[data-notification-read='true']"

      uncheck "Only show unread"
      assert_selector "[data-notification-read='true']"
    end
  end

  test "the dot marks one notification read and back, and the card heading names its board and list" do
    find("button[aria-label*='Notifications']", match: :first).click
    card = cards(:one)

    within("#notifications_list") do
      assert_selector "[data-notification-card]", text: "#{card.list.board.name}: #{card.list.name}"
      uncheck "Only show unread"

      within("#notification_#{@unread.id}") { click_button "Mark read" }
      assert_selector "#notification_#{@unread.id}[data-notification-read='true']"
      assert_eventually(message: "never marked read") { @unread.reload.read? }

      within("#notification_#{@unread.id}") { click_button "Mark unread" }
      assert_selector "#notification_#{@unread.id}[data-notification-read='false']"
      assert_eventually(message: "never marked unread") { !@unread.reload.read? }
    end
  end
end
