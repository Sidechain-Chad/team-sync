require "test_helper"

# "Cancel my account" (Devise's registrations#destroy): the account and the boards
# they created go; what they wrote on other people's boards stays, as "Deleted User".
class CancelAccountTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @owner = users(:one)
    @board = @owner.boards.create!(name: "Launch")
    @card  = @board.lists.create!(name: "Doing").cards.create!(title: "Poster")
    @card.card_watchers.create!(user: @owner)
    @kit = User.create!(email: "kit@example.com", password: "password", name: "Kit Baker")
    @board.board_users.create!(user: @kit, admin: true)
  end

  def cancel_account
    sign_in @kit
    delete user_registration_url
    assert_redirected_to new_user_session_url
    follow_redirect!
    assert_match "Your account has been successfully cancelled", response.body
    assert_not User.exists?(@kit.id)
  end

  test "someone who has commented can cancel their account, and the comment stays" do
    comment = @card.comments.create!(user: @kit, content: "Looks great")
    comment.reactions.create!(user: @kit, emoji: CommentReaction::EMOJI.first)
    @card.log_activity(@kit, "moved", "To do to Doing")
    @board.log_activity(@kit, "added_list", "Doing")
    cancel_account

    assert_nil comment.reload.user_id
    assert_equal comment.created_at, comment.updated_at, "it would say (edited)"
    assert_empty comment.reactions
    sign_in @owner
    get card_url(@card), headers: { "Turbo-Frame" => "modal" }
    assert_select "##{dom_id(comment)}", text: /Deleted User.*Looks great/m
    assert_no_match "Kit Baker", response.body
    get activity_board_url(@board)
    assert_response :success
    assert_select "span", text: "Deleted User", minimum: 3
  end

  test "what they've told other people stays in the bell, without their name" do
    @card.comments.create!(user: @kit, content: "Looks great")
    @board.share_with(users(:two).email, by: @kit)
    cancel_account

    { @owner => "commented", users(:two) => "added you to this board" }.each do |person, did|
      sign_in person
      get notifications_url
      assert_select "[data-notification-read]", text: /Deleted User\s+#{did}/
      reset!
    end
  end

  # That one is from nobody, and is named after its card.
  test "a due date reminder isn't taken for a deleted person's" do
    Notification.create!(recipient: @owner, actor: nil, notifiable: @card, action: "due_soon")
    sign_in @owner
    get notifications_url
    assert_select "[data-notification-read]", text: /Poster/
    assert_no_match "Deleted User", response.body
  end

  test "the boards they created go, whoever is on them" do
    mine = @kit.boards.create!(name: "Kit's own")
    mine.board_users.create!(user: @owner)
    card = mine.lists.create!(name: "Any").cards.create!(title: "Any")
    card.comments.create!(user: @owner, content: "Mine")
    card.log_activity(@owner, "moved", "x")
    mine.share_with("new@example.com", by: @owner)
    cancel_account
    assert_not Board.exists?(mine.id)
    assert Board.exists?(@board.id)
  end

  test "the page says what goes and what stays" do
    sign_in @kit
    get edit_user_registration_url
    assert_select "p", text: /every board you created, for everyone on them.*comments and activity on other boards stay.*Deleted User/m
  end

  # By the database, so that anything saved as they delete their account is covered.
  test "nothing they've left on a board stops the account being deleted" do
    @card.update_columns(assignee_id: @kit.id)
    comment  = @card.comments.create!(user: @kit, content: "Looks great")
    activity = @card.log_activity(@kit, "moved", "x")
    told     = Notification.create!(recipient: @owner, actor: @kit, notifiable: @card, action: "comment")
    invites  = { inviter: "theirs@example.com", admin_by: "admin@example.com" }.map do |as, email|
      @board.invitations.create!({ inviter: @owner, email: email }.merge(as => @kit))
    end
    BoardUser.where(user: @kit).delete_all

    User.where(id: @kit.id).delete_all
    assert_nil comment.reload.user_id
    assert_nil activity.reload.user_id
    assert_nil told.reload.actor_id
    assert_nil @card.reload.assignee_id
    assert_not BoardInvitation.exists?(invites.first.id)
    assert_not invites.last.reload.admin?
  end
end
