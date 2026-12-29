require "test_helper"

# A notice waits for the next page in the session cookie, which holds 4 KB: one with
# something very long in it used to give an error page, after the change was saved.
class LongNamesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  LONG = "Long" * 1500

  setup do
    @owner = users(:one)
    @board = @owner.boards.create!(name: "Launch")
    sign_in @owner
  end

  # Some characters take up to six bytes there, and other things are kept in it too.
  test "a board with a very long name can be closed" do
    get account_profile_url, headers: { "Referer" => search_url(q: "q" * 400) }
    assert_operator session[:account_return_to].length, :>, 400

    [LONG, "<" * 5000, "🎉" * 5000, "<" * 240].each do |name|
      board = @owner.boards.create!(name: name)
      patch close_board_url(board)
      assert_response :redirect
      assert board.reload.closed?
      assert_operator cookies["_team_sync_session"].bytesize, :<, 3500
    end
  end

  test "a new board says which invites didn't work, however many did" do
    User.create!(email: "gone@example.com", password: "password").deactivate!
    pasted = Array.new(40) { |n| "somebody#{n}@example.com" }.join("; ") # one address, as only commas separate them
    { 12 => nil, 60 => /Too many invites in the last hour to invite .* and 35 more; try again later/ }.each do |count, limited|
      BoardInviteSend.delete_all
      invited = Array.new(count) { |n| "somebody.number.#{n}@a-longer-example.com" }
      post boards_url, params: { board: { name: "Party" }, emails: [*invited, "bob", pasted, "gone@example.com"].join(", ") }
      assert_response :redirect
      assert_match "Invites sent to somebody.number.0@a-longer-example.com, ", flash[:notice]
      assert_match "Not an email address: bob, somebody0@example.com; ", flash[:notice]
      assert_match "Not added, because their account is deactivated: gone@example.com.", flash[:notice]
      assert_match limited, flash[:notice] if limited
    end
  end

  test "someone with a very long name, or address, can be shared with" do
    [User.create!(email: "kit@example.com", password: "password", name: LONG),
     User.create!(email: "#{LONG}@example.com", password: "password")].each do |person|
      sign_in @owner
      post board_board_users_url(@board), params: { email: person.email }
      assert_response :redirect
      assert_match(/\ALong.*\.\.\. added to the board\.\z/i, flash[:notice])

      patch board_board_user_url(@board, @board.board_users.find_by!(user: person)), params: { role: "admin" }
      assert_response :redirect
      assert_match(/\ALong.*\.\.\. is now an admin\.\z/i, flash[:notice])
    end
  end

  test "a name can be 100 characters, and no more" do
    patch account_profile_url, params: { user: { name: "k" * 101 } }
    assert_response :unprocessable_entity
    assert_select "p", text: "is too long (maximum is 100 characters)"
    assert_select "input[name='user[name]'][value=?]", "k" * 101 # to shorten, not type again

    patch account_profile_url, params: { user: { name: "k" * 100 } }
    assert_redirected_to account_profile_url
    assert_equal "k" * 100, @owner.reload.name
  end
end
