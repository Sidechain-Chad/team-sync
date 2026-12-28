require "test_helper"
require "minitest/mock"

# Trello's Share board: an email with an account is added at once (and told,
# with a notification); an email with no account gets an invite email, shows
# in Share as invited, and joins the board once they sign up or sign in from
# the invite's link. A board can also have an invite link that anyone signed
# in can use to join. Joining always goes through a secret token: emails
# aren't verified here, so an address alone proves nothing.
class BoardInvitationsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper

  setup do
    @owner = users(:one)
    @board = boards(:one)
    sign_in @owner
  end

  def invite(email)
    post board_board_users_url(@board, from_share: true), params: { email: email }
  end

  # --- sharing ---

  test "sharing to an email with no account saves an invite, emails it and logs it" do
    assert_emails 1 do
      invite "newperson@example.com"
    end

    invitation = @board.invitations.sole
    assert_equal "newperson@example.com", invitation.email
    assert_equal @owner, invitation.inviter
    mail = ActionMailer::Base.deliveries.last
    assert_equal ["newperson@example.com"], mail.to
    assert_includes mail.body.encoded, "/invitations/#{invitation.token}"
    assert_equal [["invited_member", @owner.id]],
                 @board.board_activities.pluck(:action, :user_id)
    assert_redirected_to share_board_url(@board)
    assert_equal "Invite sent to newperson@example.com.", flash[:notice]
  end

  test "an email is invited once, whatever its case, and sharing again resends it" do
    invite "  NewPerson@Example.com "
    travel BoardInvitation::RESEND_AFTER + 1.minute # past the resend wait (see below)
    assert_emails 1 do
      invite "newperson@example.com"
    end

    assert_equal ["newperson@example.com"], @board.invitations.pluck(:email)
    assert_equal 1, @board.board_activities.where(action: "invited_member").count
    assert_equal "Invite sent again to newperson@example.com.", flash[:notice]
  end

  test "something that isn't an email address invites no one" do
    assert_no_emails { invite "not an email" }

    assert_empty @board.invitations
    assert_equal "That doesn't look like an email address.", flash[:alert]
  end

  test "sharing to an existing account adds them, tells them, and sends no invite" do
    friend = User.create!(email: "friend@example.com", password: "password", name: "Friend")

    assert_no_emails { invite "Friend@example.com" }

    assert @board.members.include?(friend)
    assert_empty @board.invitations
    note = friend.notifications.sole
    assert_equal ["added_to_board", @board, @owner], [note.action, note.notifiable, note.actor]
  end

  test "a member who switched off Added to a board isn't notified" do
    friend = User.create!(email: "quiet@example.com", password: "password",
                          notification_preferences: { "added_to_board" => false })

    invite friend.email

    assert @board.members.include?(friend)
    assert_empty friend.notifications
  end

  test "if the invite email can't be sent, the invite is kept and the owner is told" do
    failing = ->(*) { raise Net::SMTPAuthenticationError.new("no SMTP") }

    BoardInvitationMailer.stub(:invite, failing) { invite "newperson@example.com" }

    assert_equal 1, @board.invitations.count
    assert_match "couldn't be sent", flash[:alert]
  end

  test "a member can't invite once that's limited to admins, nor the owner to someone else's board" do
    @board.update!(members_manage_people: false)
    member = users(:two)
    @board.board_users.find_or_create_by!(user: member)
    sign_in member

    post board_board_users_url(@board), params: { email: "newperson@example.com" }
    assert_response :not_found

    sign_in @owner
    post board_board_users_url(boards(:two)), params: { email: "x@example.com" }
    assert_response :not_found
    assert_equal 0, BoardInvitation.count
  end

  # --- cancelling an invite ---

  test "the owner can cancel an invite, and its link stops working" do
    invite "newperson@example.com"
    invitation = @board.invitations.sole

    delete board_board_invitation_url(@board, invitation, from_share: true)
    assert_redirected_to share_board_url(@board)
    assert_empty @board.invitations

    sign_in User.create!(email: "newperson@example.com", password: "password")
    get accept_invitation_url(invitation.token)
    assert_not @board.members.exists?(email: "newperson@example.com")
  end

  test "an invite on someone else's board can't be cancelled" do
    other = boards(:two).invitations.create!(email: "theirs@example.com", inviter: users(:two))

    delete board_board_invitation_url(boards(:two), other)
    assert_response :not_found
    sign_in @owner # a 404 doesn't keep the session
    delete board_board_invitation_url(@board, other)
    assert_response :not_found
    assert BoardInvitation.exists?(other.id)
  end

  # --- accepting an emailed invite ---

  test "opening the invite signed in joins the board and uses up the invite" do
    invitation = @board.invitations.create!(email: "newperson@example.com", inviter: @owner)
    newcomer = User.create!(email: "newperson@example.com", password: "password", name: "New Person")
    sign_in newcomer

    get accept_invitation_url(invitation.token)

    assert_redirected_to board_url(@board)
    assert @board.members.include?(newcomer)
    assert_not BoardInvitation.exists?(invitation.id)
    assert_equal ["joined_board", newcomer.id], @board.board_activities.order(:id).last.then { |a| [a.action, a.user_id] }
  end

  test "opening the invite signed out leads to sign-up with the email filled in, then onto the board" do
    invitation = @board.invitations.create!(email: "newperson@example.com", inviter: @owner)
    sign_out @owner

    get accept_invitation_url(invitation.token)
    assert_redirected_to new_user_registration_url(email: "newperson@example.com")
    follow_redirect!
    assert_select "input[name='user[email]'][value='newperson@example.com']"

    post user_registration_url, params: { user: { email: "newperson@example.com", password: "password", password_confirmation: "password" } }
    assert_redirected_to accept_invitation_url(invitation.token)
    follow_redirect!
    assert_redirected_to board_url(@board)
    assert @board.members.exists?(email: "newperson@example.com")
  end

  test "someone with an account can sign in from the invite instead" do
    invitation = @board.invitations.create!(email: "friend@example.com", inviter: @owner)
    friend = User.create!(email: "friend@example.com", password: "password")
    sign_out @owner

    get accept_invitation_url(invitation.token)
    post user_session_url, params: { user: { email: friend.email, password: "password" } }
    assert_redirected_to accept_invitation_url(invitation.token)
    follow_redirect!

    assert @board.members.include?(friend)
  end

  test "an unknown or cancelled invite joins nothing" do
    get accept_invitation_url("not-a-real-token")

    assert_redirected_to root_url
    assert_equal "That invite is no longer valid.", flash[:alert]
  end

  # --- the invite link ---

  test "the owner can create an invite link and delete it again" do
    post board_invite_link_url(@board, from_share: true)
    token = @board.reload.invite_token
    assert token.present?
    assert_redirected_to share_board_url(@board)

    delete board_invite_link_url(@board, from_share: true)
    assert_nil @board.reload.invite_token

    sign_in User.create!(email: "late@example.com", password: "password")
    get join_board_url(token)
    assert_equal "That invite is no longer valid.", flash[:alert]
    assert_not @board.members.exists?(email: "late@example.com")
  end

  test "creating the link again replaces the old one" do
    post board_invite_link_url(@board)
    old = @board.reload.invite_token
    post board_invite_link_url(@board)

    assert_not_equal old, @board.reload.invite_token
  end

  test "limited to admins, a member can't manage the invite link, nor the owner another board's" do
    @board.update!(members_manage_people: false)
    member = users(:two)
    @board.board_users.find_or_create_by!(user: member)
    sign_in member

    post board_invite_link_url(@board)
    assert_response :not_found
    assert_nil @board.reload.invite_token

    sign_in @owner
    post board_invite_link_url(boards(:two))
    assert_response :not_found
  end

  test "anyone signed in can join with the link, once" do
    @board.regenerate_invite_link!
    joiner = User.create!(email: "joiner@example.com", password: "password")
    sign_in joiner

    get join_board_url(@board.invite_token)
    get join_board_url(@board.invite_token)

    assert_redirected_to board_url(@board)
    assert_equal 1, @board.board_users.where(user: joiner).count
    assert_equal 1, @board.board_activities.where(action: "joined_board", user: joiner).count
  end

  test "the link signed out leads to sign-in, then onto the board" do
    @board.regenerate_invite_link!
    joiner = User.create!(email: "joiner@example.com", password: "password")
    sign_out @owner

    get join_board_url(@board.invite_token)
    assert_redirected_to new_user_session_url
    post user_session_url, params: { user: { email: joiner.email, password: "password" } }
    assert_redirected_to join_board_url(@board.invite_token)
    follow_redirect!

    assert @board.members.include?(joiner)
  end

  test "the owner opening their own link stays the owner, with no member row" do
    @board.board_users.where(user: @owner).delete_all # the fixtures give the owner a row
    @board.regenerate_invite_link!

    get join_board_url(@board.invite_token)

    assert_redirected_to board_url(@board)
    assert_not @board.board_users.exists?(user: @owner)
  end

  # --- an invite goes once they're in ---
  #
  # However someone ends up on the board (the invite link, or an account they
  # made themselves and were then added with), their pending invite is done:
  # it mustn't stay in Share as Invited beside them as a member.

  test "joining with the invite link clears that person's pending invite" do
    @board.invitations.create!(email: "newperson@example.com", inviter: @owner)
    @board.regenerate_invite_link!
    sign_in User.create!(email: "NewPerson@example.com", password: "password")

    get join_board_url(@board.invite_token)

    assert_empty BoardInvitation.where(board: @board)
  end

  test "adding someone who signed up on their own clears their pending invite" do
    @board.invitations.create!(email: "newperson@example.com", inviter: @owner)
    User.create!(email: "newperson@example.com", password: "password")

    invite "newperson@example.com"

    assert @board.members.exists?(email: "newperson@example.com")
    assert_empty BoardInvitation.where(board: @board)
  end

  # --- one membership per person ---
  #
  # A double-clicked invite link sends two joins at once. Both found no
  # membership and both inserted one, so removing the person in Share deleted
  # one row and left them on the board through the other. board_users now has
  # a unique index, and a join that loses the race counts as already joined.

  test "a double-clicked invite link makes one membership and one event" do
    # A fixture user, so the racing connection can see it. The emailed invite,
    # not the board's invite link: setting the link updates the board row,
    # whose lock would block the racing insert's foreign-key check.
    joiner = users(:two)
    invitation = @board.invitations.create!(email: joiner.email, inviter: @owner)
    sign_in joiner

    race_insert("board_users", { board_id: @board.id, user_id: joiner.id }) do
      get accept_invitation_url(invitation.token)
    end

    assert_redirected_to board_url(@board)
    assert_equal 1, BoardUser.where(board: @board, user: joiner).count
    assert_empty @board.board_activities.where(action: "joined_board", user: joiner)
  end

  test "the database refuses a second membership for the same person" do
    friend = User.create!(email: "friend@example.com", password: "password")
    @board.board_users.create!(user: friend)

    assert_raises(ActiveRecord::RecordNotUnique) do
      BoardUser.insert_all!([{ board_id: @board.id, user_id: friend.id, created_at: Time.current, updated_at: Time.current }])
    end
  end

  # --- invites can't be used to flood an inbox ---
  #
  # Each Share to a pending address used to email it again, with no limit,
  # and the subject carries the board's (user-chosen) name: a ready-made way
  # to send anyone repeated mail from the app's address. Resends now wait a
  # few minutes, and one person can send only so many new invites an hour.

  test "sharing again to a pending invite within a few minutes doesn't email again" do
    invite "newperson@example.com"

    assert_no_emails { invite "newperson@example.com" }
    assert_equal "An invite was just sent to newperson@example.com. You can send it again in a few minutes.", flash[:notice]

    travel BoardInvitation::RESEND_AFTER + 1.minute do
      assert_emails(1) { invite "newperson@example.com" }
    end
  end

  test "one person can send only so many new invites an hour" do
    BoardInviteSend::HOURLY_LIMIT.times { |i| invite "batch#{i}@example.com" }

    assert_no_emails { invite "one-too-many@example.com" }
    assert_not @board.invitations.exists?(email: "one-too-many@example.com")
    assert_match "too many invites", flash[:alert]

    travel 61.minutes do
      assert_emails(1) { invite "one-too-many@example.com" }
    end
  end

  # The limit counted the invites that still existed, so cancelling them gave
  # the allowance back, and resends weren't counted at all: twenty pending
  # addresses could be re-sent every few minutes, hundreds of emails an hour.
  # It counts emails sent now, resends included, whatever happens to the
  # invites afterwards.

  test "cancelling invites doesn't give back the hourly allowance" do
    BoardInviteSend::HOURLY_LIMIT.times { |i| invite "batch#{i}@example.com" }
    @board.invitations.each { |invitation| delete board_board_invitation_url(@board, invitation) }

    assert_no_emails { invite "one-too-many@example.com" }
    assert_match "too many invites", flash[:alert]
  end

  test "resending an invite counts toward the hourly limit" do
    half = BoardInviteSend::HOURLY_LIMIT / 2
    half.times { |i| invite "batch#{i}@example.com" }
    travel BoardInvitation::RESEND_AFTER + 1.minute
    half.times { |i| invite "batch#{i}@example.com" }
    travel BoardInvitation::RESEND_AFTER + 1.minute # still inside the hour

    assert_no_emails { invite "batch0@example.com" }
    assert_match "too many invites", flash[:alert]
    assert_no_emails { invite "one-too-many@example.com" }
    assert_match "too many invites", flash[:alert]
  end

  # A send was counted before its email was tried, so with email not set up,
  # twenty failed tries hit the limit with nothing sent.
  test "an invite email that fails to send doesn't count toward the limit" do
    failing = ->(*) { raise Net::SMTPAuthenticationError.new("no SMTP") }
    BoardInvitationMailer.stub(:invite, failing) do
      BoardInviteSend::HOURLY_LIMIT.times { |i| invite "batch#{i}@example.com" }
    end

    assert_emails(1) { invite "works-now@example.com" }
    assert_equal 1, BoardInviteSend.where(sender: @owner).count
  end

  # The resend wait started when the invite was saved, so if its email
  # failed, sharing again said "An invite was just sent" and wouldn't retry.

  test "an invite whose email failed can be sent again straight away" do
    failing = ->(*) { raise Net::SMTPAuthenticationError.new("no SMTP") }
    BoardInvitationMailer.stub(:invite, failing) { invite "newperson@example.com" }

    assert_emails(1) { invite "newperson@example.com" }
    assert_equal "Invite sent again to newperson@example.com.", flash[:notice]
  end

  # The wait starts once the email is out, so a double-clicked Share used to
  # find the saved invite still unsent mid-send and email it a second time.
  # The send is claimed before mailing now.
  test "a second Share while the invite's email is still sending doesn't email again" do
    original = BoardInvitationMailer.method(:invite)
    calls = 0
    second = nil
    sending = lambda do |invitation|
      calls += 1
      second = @board.share_with("newperson@example.com", by: @owner) if calls == 1
      original.call(invitation)
    end

    assert_emails 1 do
      BoardInvitationMailer.stub(:invite, sending) { invite "newperson@example.com" }
    end
    assert_equal :recently_sent, second.status
    assert_equal "Invite sent to newperson@example.com.", flash[:notice]
  end

  # --- removing a member ---

  # Their "added you to this board" notification stayed in the bell, naming
  # the board and leading to a 404.
  test "removing a member clears their added-to-board notification" do
    friend = User.create!(email: "friend@example.com", password: "password")
    invite friend.email
    other_board_note = Notification.create!(recipient: friend, actor: users(:two), notifiable: boards(:two), action: "added_to_board")

    delete board_board_user_url(@board, @board.board_users.find_by!(user: friend))

    assert_equal [other_board_note], friend.notifications.reload.to_a
  end

  # Like Trello, the invite link still lets them back in: say so, and how to
  # stop it, when the board has one.
  test "removing a member says the invite link still lets them back in" do
    friend = User.create!(email: "friend@example.com", password: "password")
    @board.add_member(friend)
    @board.regenerate_invite_link!

    delete board_board_user_url(@board, @board.board_users.find_by!(user: friend))

    assert_equal "Member removed. They can still join with the board's invite link: " \
                 "delete or replace the link in Share to stop that.", flash[:notice]
  end

  test "with no invite link, removing a member just says so" do
    friend = User.create!(email: "friend@example.com", password: "password")
    @board.add_member(friend)

    delete board_board_user_url(@board, @board.board_users.find_by!(user: friend))

    assert_equal "Member removed.", flash[:notice]
  end

  # --- the Share dialog ---

  test "Share lists pending invites and the invite link for the owner" do
    @board.invitations.create!(email: "pending@example.com", inviter: @owner)
    @board.regenerate_invite_link!

    get share_board_url(@board)

    assert_select "li", text: /pending@example\.com.*Invited/m
    assert_match "Anyone with the link can join as a member", response.body
    assert_match join_board_url(@board.invite_token), response.body
  end

  test "limited to admins, a member sees who's invited but can't manage invites or the link" do
    @board.update!(members_manage_people: false)
    @board.invitations.create!(email: "pending@example.com", inviter: @owner)
    @board.regenerate_invite_link!
    member = users(:two)
    @board.board_users.find_or_create_by!(user: member)
    sign_in member

    get share_board_url(@board)

    assert_match "pending@example.com", response.body
    assert_no_match join_board_url(@board.invite_token), response.body
    assert_select "form[action*='board_invitations']", 0
  end

  test "deleting a board deletes its invites" do
    @board.invitations.create!(email: "pending@example.com", inviter: @owner)
    @board.close!

    assert_difference -> { BoardInvitation.count }, -1 do
      delete board_url(@board)
    end
  end

  # The owner (or a member) opening the emailed link to check it used the
  # invite up without anyone joining, so the invitee got "no longer valid".
  test "someone already on the board opening an emailed invite leaves it for the invitee" do
    invite "newperson@example.com"
    token = @board.invitations.sole.token

    get accept_invitation_url(token: token) # the owner
    assert_redirected_to board_url(@board)

    member = User.create!(email: "already-on@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_in member
    get accept_invitation_url(token: token)

    assert @board.invitations.exists?(token: token), "the invite was used up by someone already on the board"

    invitee = User.create!(email: "invitee@example.com", password: "password")
    sign_in invitee
    get accept_invitation_url(token: token)
    assert @board.board_users.exists?(user: invitee)
    assert_not BoardInvitation.exists?(token: token), "a used invite is gone"
  end
end
