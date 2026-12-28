require "test_helper"

class BoardUsersControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one) # owner of boards(:one)
    @board = boards(:one)
    sign_in @user
  end

  test "owner can add a member by email" do
    invitee = users(:two)

    assert_difference('BoardUser.count', 1) do
      post board_board_users_url(@board), params: { email: invitee.email }
    end
    assert_redirected_to edit_board_url(@board)
  end

  test "adding the owner's own email adds no member and logs nothing" do
    @board.board_users.where(user: @user).delete_all # the fixtures give the owner a row

    assert_no_difference ["BoardUser.count", "Activity.count"] do
      post board_board_users_url(@board), params: { email: @user.email }
    end
    assert_redirected_to edit_board_url(@board)
  end

  test "owner can remove a member" do
    membership = @board.board_users.create!(user: users(:two))

    assert_difference('BoardUser.count', -1) do
      delete board_board_user_url(@board, membership)
    end
    assert_redirected_to edit_board_url(@board)
  end

  test "removing a member stops their notifications through list watching" do
    member = users(:two)
    membership = @board.board_users.create!(user: member)
    list = lists(:one)
    ListWatcher.create!(list: list, user: member)

    delete board_board_user_url(@board, membership)

    post list_cards_url(list), params: { card: { title: "After they left" } }, as: :turbo_stream
    assert_not Notification.exists?(recipient: member, action: "cards_created")
  end

  test "removing a member takes them off cards, live, and stops card notifications" do
    member = users(:two)
    membership = @board.board_users.create!(user: member)
    card = lists(:one).cards.create!(title: "They were on this")
    card.members << member
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) { delete board_board_user_url(@board, membership) }

    assert_match(/action="replace" target="#{ActionView::RecordIdentifier.dom_id(card)}"/, broadcasts.join)
    post card_comments_url(card), params: { comment: { content: "Still there?" } }, as: :turbo_stream
    assert_not Notification.exists?(recipient: member, action: "comment") # notifiable is the comment
  end

  # By default they can, as in Trello: BoardRolesTest.
  test "a shared member cannot add other members once that's limited to admins" do
    @board.update!(members_manage_people: false)
    member = User.create!(email: "member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    assert_no_difference('BoardUser.count') do
      post board_board_users_url(@board), params: { email: users(:two).email }
    end
    assert_response :not_found
  end

  test "a shared member cannot remove other members once that's limited to admins" do
    @board.update!(members_manage_people: false)
    member = User.create!(email: "member@example.com", password: "password")
    membership = @board.board_users.create!(user: member)
    other_membership = @board.board_users.create!(user: users(:two))
    sign_out @user
    sign_in member

    assert_no_difference('BoardUser.count') do
      delete board_board_user_url(@board, other_membership)
    end
    assert_response :not_found
  end

  test "owner cannot remove a membership row belonging to a different board" do
    other_board = boards(:two)
    foreign_membership = other_board.board_users.create!(user: users(:one))

    assert_no_difference('BoardUser.count') do
      delete board_board_user_url(@board, foreign_membership)
    end
    assert_response :not_found
  end

  # They can't sign in, and the board's member list leaves them out, so
  # "added" would have the owner waiting for someone who can't come.
  test "sharing with a deactivated account adds nobody and says why" do
    gone = User.create!(email: "gone@example.com", password: "password", name: "Gone")
    gone.update!(deactivated_at: 1.day.ago)

    assert_no_difference ["BoardUser.count", "Notification.count", "Activity.count"] do
      post board_board_users_url(boards(:one)), params: { email: "gone@example.com" }
    end
    assert_match "deactivated", flash[:alert]
  end
end
