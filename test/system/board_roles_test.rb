require "application_system_test_case"

# Trello's roles in the Share dialog: an admin picks each person's from a menu
# that saves when it's changed.
class BoardRolesSystemTest < ApplicationSystemTestCase
  FAILED = "That may not have been saved. Try again, or reload the page."

  setup do
    @board = boards(:one)
    @mel = User.create!(email: "mel@example.com", password: "password", name: "Mel")
    @row = @board.board_users.create!(user: @mel)
  end

  def open_share(user)
    sign_in_as user
    visit board_path(@board)
    verified_interaction("open Share", effect: -> { has_css?("#share_board_title") }) { click_link "Share" }
  end

  def role_menu(label) = find("select[aria-label='#{label}']")

  test "making someone an admin, and adding someone as one" do
    open_share users(:one)

    role_menu("Role of Mel").select "Admin"
    assert_text "Mel is now an admin."
    assert_equal "admin", role_menu("Role of Mel").value
    assert @row.reload.admin?

    fill_in "Email address", with: users(:two).email
    role_menu("Add them as").select "Admin"
    click_button "Share"
    assert_text "added to the board."
    assert_equal "admin", role_menu("Role of #{users(:two).display_name}").value
  end

  test "a role that couldn't be saved goes back, and says so" do
    open_share users(:one)

    go_offline
    role_menu("Role of Mel").select "Admin"
    assert_text FAILED
    assert_equal "member", role_menu("Role of Mel").value

    go_online
    role_menu("Role of Mel").select "Admin"
    assert_text "Mel is now an admin."
    assert_no_text FAILED
  ensure
    go_online
  end

  test "an address that couldn't be shared with is still there to try again" do
    open_share users(:one)

    go_offline
    fill_in "Email address", with: "kit@example.com"
    click_button "Share"
    assert_text FAILED
    assert_field "Email address", with: "kit@example.com"

    go_online
    click_button "Share"
    assert_css "li", text: "kit@example.com"
  ensure
    go_online
  end

  # A 404 page has no Share in it to show: it used to become "Content missing".
  test "Share stays, and says so, when the answer is an error page" do
    open_share @mel
    @board.board_users.delete_all # Mel's off the board

    fill_in "Email address", with: "kit@example.com"
    click_button "Share"
    assert_text FAILED
    assert_css "#share_board_title"
    assert_no_text "Content missing"
  end

  # Signed out by changing the password on another device: the answer is the sign-in
  # page, which has no Share. (Signing out in another tab is a 422, as the page's
  # CSRF token goes with it: that says to reload, which gets there too.)
  test "saving something in Share once signed out goes to the sign-in page" do
    open_share users(:one)
    page.driver.browser.manage.delete_all_cookies

    uncheck "Members can add and remove people"
    assert_current_path new_user_session_path
    assert_button "Sign in"
    assert_no_text "Content missing"
    assert @board.reload.members_manage_people?
  end

  # Its answer is Share, drawn again: over whatever had been opened by then.
  test "Share can't be used or closed while something in it is saving" do
    oli = User.create!(email: "oli@example.com", password: "password", name: "Oli")
    @board.board_users.create!(user: oli)
    open_share users(:one)
    remove = find("button[aria-label='Remove Oli']")

    slow_network
    role_menu("Role of Mel").select "Admin"
    assert_css "[role=dialog][aria-busy=true]"
    page.driver.browser.action.move_to(remove.native).click.perform # wherever that lands
    page.driver.browser.action.move_to_location(5, 300).click.perform # the backdrop
    page.driver.browser.action.send_keys(:escape).perform
    assert_equal 1, evaluate_script("document.querySelectorAll('[role=dialog][aria-busy=true]').length")

    assert_text "Mel is now an admin."
    assert BoardUser.exists?(user: oli)
    find("[aria-label=Close]").click
    assert_no_css "#share_board_title"
  ensure
    go_online
  end

  test "Share can still be used when only the start of an answer arrives" do
    open_share users(:one)
    page.execute_script(<<~JS)
      const cutOff = async () => {
        const body = new ReadableStream({ pull(controller) { controller.error(new TypeError("network error")) } })
        return new Response(body, { status: 200, headers: { "Content-Type": "text/html" } })
      }
      window.fetch = cutOff
      window.Turbo = { ...window.Turbo, fetch: cutOff }
    JS

    role_menu("Role of Mel").select "Admin"
    assert_text FAILED
    assert_equal "member", role_menu("Role of Mel").value
    find("[aria-label=Close]").click
    assert_no_css "#share_board_title"
  end

  test "Share left open while an invite is used says so, and is shown again" do
    invitation = @board.invitations.create!(email: "kit@example.com", inviter: users(:one))
    open_share users(:one)
    invitation.destroy!

    role_menu("Role of kit@example.com").select "Admin"
    assert_text "this board's members have changed"
    assert_css "#share_board_title"
    assert_no_text "kit@example.com"
  end

  test "an admin changes what someone is invited as" do
    invitation = @board.invitations.create!(email: "kit@example.com", inviter: users(:one))
    open_share users(:one)

    role_menu("Role of kit@example.com").select "Admin"
    assert_text "kit@example.com is now invited as an admin."
    assert invitation.reload.admin?
  end

  test "on a phone, everyone in a long Share dialog can be reached" do
    8.times { |n| @board.invitations.create!(email: "guest#{n}@example.com", inviter: users(:one)) }
    page.current_window.resize_to(375, 700)
    open_share users(:one)

    find("button[aria-label='Cancel the invite to guest7@example.com']").click
    assert_text "Invite to guest7@example.com cancelled."
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  test "a member leaves the board from Share" do
    open_share @mel

    within("li", text: "Mel") { accept_confirm(/Leave this board/) { click_button "Leave" } }

    assert_text "You left #{@board.name}."
    assert_current_path boards_path
    assert_not BoardUser.exists?(@row.id)
  end

  test "an admin limits adding people to admins" do
    @board.regenerate_invite_link!
    open_share users(:one)
    assert_button "Copy link"

    uncheck "Members can add and remove people"
    assert_text "Only admins can add and remove people now."
    assert_button "Create link" # the old one's gone
    assert_unchecked_field "Members can add and remove people"
    assert_not @board.reload.members_manage_people?
  end

  test "limiting it goes back too if it couldn't be saved" do
    open_share users(:one)

    go_offline
    uncheck "Members can add and remove people"
    assert_text FAILED
    assert_checked_field "Members can add and remove people"
  ensure
    go_online
  end
end
