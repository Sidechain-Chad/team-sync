require "application_system_test_case"

# Asking to join a board, and an admin's answer in Share.
class JoinRequestsSystemTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @kit = User.create!(email: "kit@example.com", password: "password", name: "Kit")
  end

  test "someone asks to join, and an admin adds them from the notification" do
    sign_in_as @kit
    visit board_path(@board)
    assert_text "You can't open this board"
    assert_no_text @board.name
    click_button "Ask to join"
    assert_text "If that board exists, its admins have been asked."
    assert_current_path boards_path
    assert_eventually(message: "never asked") { Notification.exists?(recipient: users(:one), action: "asked_to_join") }
    Capybara.reset_sessions!

    sign_in_as users(:one)
    visit boards_path
    verified_interaction("open the bell", effect: -> { has_text?("asked to join this board") }) do
      find("[aria-label^='Notifications']").click
    end
    click_link(text: /asked to join this board/)

    assert_css "#share_board_title"
    assert_css "li", text: "kit@example.com"
    find("select[aria-label='Add Kit as']").select "Admin"
    find("[type=submit][aria-label='Add Kit']").click
    assert_text "Kit added to the board as an admin."
    assert_equal "admin", find("select[aria-label='Role of Kit']").value
    assert_no_text "JOIN REQUESTS"
    assert @board.admin?(@kit)

    find("[aria-label=Close]").click
    assert_no_css "#share_board_title"
  end

  # Turbo announces the page again after a redirect, sometimes only once Share has
  # loaded, when Turbo has filled in the rest of the frame's address.
  test "Share stays open when the page is announced again after it has loaded" do
    sign_in_as users(:one)
    visit board_path(@board, share: 1)
    assert_css "#share_board_title"
    execute_script(<<~JS, share_board_path(@board))
      const page = document.implementation.createHTMLDocument()
      page.body.innerHTML = `<turbo-frame id="modal" src="${arguments[0]}"></turbo-frame>`
      document.dispatchEvent(new CustomEvent("turbo:before-render", { detail: { newBody: page.body } }))
    JS
    assert_css "#share_board_title"
  end

  test "a request that's been answered is gone when the bell is opened again" do
    @board.ask_to_join(@kit)
    sign_in_as users(:one)
    visit boards_path
    bell = -> { find("[aria-label^='Notifications']").click }
    verified_interaction("open the bell", effect: -> { has_text?("asked to join this board") }, &bell)
    verified_interaction("close the bell", effect: -> { has_no_text?("asked to join this board") }, &bell)

    @board.join_requests.sole.decline!(by: users(:one))
    verified_interaction("open the bell again", effect: -> { has_text?("Only show unread") }, &bell)
    assert_no_text "asked to join this board"
  end

  test "the bell tries again after it couldn't be fetched" do
    sign_in_as users(:one)
    visit boards_path
    bell = -> { find("[aria-label^='Notifications']").click }
    verified_interaction("open the bell", effect: -> { has_text?("No notifications yet.") }, &bell)
    verified_interaction("close the bell", effect: -> { has_no_text?("No notifications yet.") }, &bell)
    @board.ask_to_join(@kit)

    go_offline
    verified_interaction("open it offline", effect: -> { has_text?("No notifications yet.") }, &bell)
    assert_no_css "#notifications_list[busy]"
    verified_interaction("close it", effect: -> { has_no_text?("No notifications yet.") }, &bell)
    go_online
    bell.call
    assert_text "asked to join this board"
  ensure
    go_online
  end

  test "an admin declines" do
    @board.join_requests.create!(user: @kit)
    sign_in_as users(:one)
    visit board_path(@board)
    verified_interaction("open Share", effect: -> { has_css?("#share_board_title") }) { click_link "Share" }

    find("button[aria-label='Decline Kit']").click
    assert_text "Kit's request was declined."
    assert_no_text "kit@example.com"
    assert_not JoinRequest.exists?
  end

  # Turbo draws a link's 404 in place, rather than loading it as a new page.
  test "asking works from a link too" do
    sign_in_as @kit
    visit boards_path
    execute_script("const a = document.createElement('a'); a.href = arguments[0]; a.textContent = 'their board'; document.querySelector('main').prepend(a)", board_path(@board))
    click_link "their board"
    click_button "Ask to join"
    assert_text "If that board exists, its admins have been asked."
    assert_eventually(message: "never asked") { @board.join_requests.exists?(user: @kit) }
  end
end
