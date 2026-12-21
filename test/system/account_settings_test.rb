require "application_system_test_case"

# Trello's Settings page (trello.com/u/<you>/account, read 2026-12-21): every
# change saves on its own (no Save button), "Select all" for the notification
# boxes, and Accessibility's "Enable keyboard shortcuts" and "Colorblind
# friendly mode".
class AccountSettingsTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    @board = boards(:one)
    @card = lists(:one).cards.create!(title: "Shortcut target")
    @green = @board.labels.find_or_create_by!(color: "green") { |l| l.name = "Ready" }
    @card.labels << @green
    sign_in_as @user
  end

  test "Select all clears and sets every notification box, saving each time" do
    visit account_settings_path
    select_all = find("input[data-settings-form-target=all]")
    assert select_all.checked?

    select_all.click
    assert_eventually(message: "Select all never saved everything off") do
      @user.reload.notification_preferences.values.uniq == [false]
    end

    uncheck "Comments"
    check "Comments"
    assert_eventually(message: "a single box never saved") { @user.reload.notifies?(:comment) }
    assert_equal true, page.evaluate_script("document.querySelector('[data-settings-form-target=all]').indeterminate")

    select_all.click
    assert_eventually(message: "Select all never saved everything on") do
      @user.reload.notification_preferences.values.uniq == [true]
    end
    assert_no_button "Save"
  end

  test "turning keyboard shortcuts off stops the board's shortcuts but not Escape" do
    visit account_settings_path
    uncheck "Enable keyboard shortcuts"
    assert_eventually(message: "shortcuts setting never saved") { !@user.reload.keyboard_shortcuts }

    visit board_path(@board)
    find("#card_#{@card.id} h4").hover
    page.driver.browser.action.send_keys("?").perform
    page.driver.browser.action.send_keys("c").perform
    sleep 0.5
    assert_no_selector "[data-keyboard-target=helpOverlay]:not(.hidden)"
    assert_nil @card.reload.archived_at, "c must not archive with shortcuts off"

    find("#card_#{@card.id} h4").click
    assert_selector "turbo-frame#modal", text: "Shortcut target"
    press_escape
    assert_no_selector "turbo-frame#modal", text: "Shortcut target"
  end

  test "colorblind friendly mode patterns the board's labels" do
    visit board_path(@board)
    pill = "#card_#{@card.id} [data-label-pill]"
    assert_equal "none", page.evaluate_script("getComputedStyle(document.querySelector('#{pill}')).backgroundImage")

    visit account_settings_path
    check "Enable colorblind friendly mode"
    assert_eventually(message: "colorblind setting never saved") { @user.reload.colorblind }

    visit board_path(@board)
    assert_selector "html[data-colorblind]"
    assert_match(/gradient/, page.evaluate_script("getComputedStyle(document.querySelector('#{pill}')).backgroundImage"))
  end
end
