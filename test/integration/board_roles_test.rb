require "test_helper"

# Trello's board roles. Everyone on a board is an admin or a member. The board's
# creator is always an admin; admins do everything only the creator used to
# (close, reopen, delete, change roles). Members add and remove people too,
# unless an admin limits that to admins ("Adding and removing members").
class BoardRolesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper

  setup do
    @owner = users(:one)
    @board = boards(:one)
    @board.board_users.delete_all # the fixtures give the owner a row
    @admin  = person("Ada", admin: true)
    @member = person("Mel")
    @other  = person("Oli")
  end

  def person(name, admin: nil)
    user = User.create!(email: "#{name.downcase}@example.com", password: "password", name: name)
    @board.board_users.create!(user: user, admin: admin || false)
    user
  end

  def row(user) = @board.board_users.find_by(user: user)

  def newcomer = @newcomer ||= User.create!(email: "new@example.com", password: "password", name: "Newt")

  def share(email, **params)
    post board_board_users_url(@board, from_share: true), params: { email: email, **params }
  end

  def change_role(user, role)
    patch board_board_user_url(@board, row(user), from_share: true), params: { role: role }
  end

  def limit_to_admins = @board.update!(members_manage_people: false)

  # The switch in Share.
  def allow_members(allowed)
    patch board_permissions_url(@board, from_share: true), params: { members_manage_people: allowed ? "1" : "0" }
  end

  # --- what an admin can do ---

  test "an admin who didn't create the board can close, reopen and delete it" do
    sign_in @admin

    patch close_board_url(@board)
    assert @board.reload.closed?

    get board_url(@board)
    assert_select "form[action=?]", reopen_board_path(@board)
    assert_select "a[href=?][data-turbo-method=delete]", board_path(@board)
    get closed_boards_url
    assert_select "form[action=?]", reopen_board_path(@board)
    assert_select "form[action=?] input[name=_method][value=delete]", board_path(@board)
    get edit_board_url(@board)
    assert_select "a[data-turbo-method=delete]", text: "Delete board"

    patch reopen_board_url(@board)
    assert_not @board.reload.closed?
    get board_url(@board)
    assert_select "a[href=?]", close_board_path(@board)
    assert_select "a[href=?]", leave_board_path(@board) # only the creator can't leave

    @board.close!
    assert_difference("Board.count", -1) { delete board_url(@board) }
  end

  test "a member can't close, reopen or delete the board" do
    sign_in @member
    patch close_board_url(@board)
    assert_response :not_found

    @board.close!
    sign_in @member # a 404 doesn't keep the session
    patch reopen_board_url(@board)
    assert_response :not_found
    sign_in @member
    delete board_url(@board)
    assert_response :not_found
    assert @board.reload.closed?
  end

  test "being an admin of one board gives nothing on another" do
    other = boards(:two)
    other.board_users.create!(user: @admin)
    outside = other.board_users.create!(user: @other)
    invitation = other.invitations.create!(email: "x@example.com", inviter: users(:two), admin_by: users(:two))

    [-> { patch close_board_url(other) },
     -> { patch board_board_user_url(other, outside), params: { role: "admin" } },
     -> { patch board_board_user_url(@board, outside), params: { role: "admin" } },
     -> { delete board_board_user_url(@board, outside) },
     -> { delete board_board_invitation_url(other, invitation) }].each do |attempt|
      sign_in @admin
      attempt.call
      assert_response :not_found
    end
    assert_not other.reload.closed?
    assert_not outside.reload.admin?
  end

  test "a stranger can't change anyone's role, add, or remove" do
    [-> { change_role(@member, "admin") },
     -> { share("x@example.com") },
     -> { delete board_board_user_url(@board, row(@member)) }].each do |attempt|
      sign_in newcomer
      attempt.call
      assert_response :not_found
    end
    assert_not row(@member).admin?
  end

  # --- adding and removing people ---

  test "a member can add people, invite by email and manage the link" do
    sign_in @member

    share newcomer.email
    assert row(newcomer)
    assert_not row(newcomer).admin?
    assert_equal ["added_to_board", @member], newcomer.notifications.sole.then { |note| [note.action, note.actor] }

    assert_emails(1) { share "invited@example.com" }
    delete board_board_invitation_url(@board, @board.invitations.sole, from_share: true)
    assert_empty @board.invitations

    post board_invite_link_url(@board, from_share: true)
    assert @board.reload.invite_token
    delete board_invite_link_url(@board, from_share: true)
    assert_nil @board.reload.invite_token
  end

  test "a member can remove a member, but not an admin" do
    sign_in @member
    delete board_board_user_url(@board, row(@other), from_share: true)
    assert_nil row(@other)

    delete board_board_user_url(@board, row(@admin))
    assert_response :not_found
    assert row(@admin)
  end

  test "an admin can remove another admin" do
    second = person("Sam", admin: true)
    sign_in @admin
    delete board_board_user_url(@board, row(second), from_share: true)
    assert_nil row(second)
  end

  test "removing yourself leaves the board, and lands somewhere you can still open" do
    sign_in @member
    delete board_board_user_url(@board, row(@member), from_share: true)
    assert_redirected_to boards_url
    assert_nil row(@member)
  end

  test "once it's limited to admins, a member can't add, invite, remove or manage the link" do
    limit_to_admins
    invitation = @board.invitations.create!(email: "pending@example.com", inviter: @owner)

    [-> { post board_board_users_url(@board), params: { email: newcomer.email } },
     -> { post board_board_users_url(@board), params: { email: "invited@example.com" } },
     -> { delete board_board_user_url(@board, row(@other)) },
     -> { delete board_board_invitation_url(@board, invitation) },
     -> { post board_invite_link_url(@board) },
     -> { delete board_invite_link_url(@board) }].each do |attempt|
      sign_in @member
      attempt.call
      assert_response :not_found
    end
    assert row(@other)
    assert_equal [invitation], @board.invitations.to_a

    sign_in @admin
    share newcomer.email
    assert row(newcomer)

    sign_in @member
    delete leave_board_url(@board) # leaving is always yours to do
    assert_nil row(@member)
  end

  test "only an admin can change who adds and removes people" do
    sign_in @member
    get share_board_url(@board)
    assert_select "input[name=members_manage_people]", 0
    allow_members false
    assert_equal OUT_OF_DATE, flash[:alert]
    patch board_url(@board), params: { board: { members_manage_people: "0" } }
    assert @board.reload.members_manage_people?

    sign_in @admin
    get share_board_url(@board)
    assert_select "input[type=checkbox][name=members_manage_people][checked]"
    allow_members false
    assert_not @board.reload.members_manage_people?
    assert_redirected_to share_board_url(@board)
    assert_equal "Only admins can add and remove people now.", flash[:notice]
    follow_redirect!
    assert_select "input[type=checkbox][name=members_manage_people]:not([checked])"

    allow_members true
    assert @board.reload.members_manage_people?
    assert_equal "Members can add and remove people now.", flash[:notice]
  end

  test "who adds people can't be changed on a board you aren't on, but can on a closed one" do
    sign_in newcomer
    allow_members false
    assert_response :not_found
    assert @board.reload.members_manage_people?

    @board.close!
    sign_in @admin
    allow_members false
    assert_not @board.reload.members_manage_people?
  end

  # Any member could have copied it while they were allowed to.
  test "limiting it to admins turns the invite link off" do
    @board.regenerate_invite_link!
    old = @board.invite_token
    sign_in @admin
    allow_members false
    assert_nil @board.reload.invite_token
    assert_match "The invite link was turned off.", flash[:notice]

    post board_invite_link_url(@board) # an admin's own link is theirs to make
    allow_members false
    assert @board.reload.invite_token
    assert_no_match "invite link", flash[:notice]

    sign_in newcomer
    get join_board_url(old)
    assert_nil row(newcomer)
  end

  # --- choosing and changing roles ---

  test "an admin shares with someone as an admin" do
    sign_in @admin
    share newcomer.email, role: "admin"
    assert row(newcomer).admin?
  end

  test "a member can't add someone as an admin" do
    sign_in @member
    share newcomer.email, role: "admin"
    assert_nil row(newcomer)
    assert_match "Only an admin", flash[:alert]
  end

  test "an admin changes someone's role, and the board's activity says so" do
    sign_in @admin
    change_role @member, "admin"
    assert_redirected_to share_board_url(@board)
    assert row(@member).admin?
    change_role @member, "admin" # a stale dialog: nothing changes
    change_role @member, "member"
    assert_not row(@member).admin?

    assert_equal ["made Mel an admin of this board", "made Mel a normal member of this board"],
                 @board.board_activities.order(:id).map(&:message)
  end

  test "a role that isn't one changes nothing" do
    sign_in @admin
    change_role @admin, "owner"
    assert_response :bad_request
    assert row(@admin).admin?
  end

  test "a member can't change roles, their own included" do
    [@member, @other, @admin].each do |user|
      sign_in @member
      patch board_board_user_url(@board, row(user)), params: { role: "admin" }
      assert_response :not_found
    end
    assert_equal [@admin], @board.board_users.where(admin: true).map(&:user)
  end

  test "an admin can step down" do
    sign_in @admin
    change_role @admin, "member"
    follow_redirect!
    assert_response :success
    assert_not row(@admin).admin?
    assert_select "select[name=role]", 0
  end

  # They once added their own email, which left the creator a row of their own.
  test "the board's creator can't be demoted or removed" do
    stray = @board.board_users.create!(user: @owner)

    sign_in @admin
    patch board_board_user_url(@board, stray), params: { role: "member" }
    assert_response :not_found
    sign_in @admin
    delete board_board_user_url(@board, stray)
    assert_response :not_found
    assert @board.admin?(@owner)
  end

  # --- invites carry the role ---

  test "someone invited as an admin joins as one" do
    sign_in @admin
    share "invited@example.com", role: "admin"

    sign_in newcomer
    get accept_invitation_url(@board.invitations.sole.token)
    assert row(newcomer).admin?
  end

  test "the invite link always joins as a member" do
    @board.regenerate_invite_link!
    sign_in newcomer
    get join_board_url(@board.invite_token)
    assert_not row(newcomer).admin?
  end

  test "an admin sharing again changes a pending invite's role; a member doesn't" do
    sign_in @admin
    share "invited@example.com"
    assert_no_emails { share "invited@example.com", role: "admin" } # just sent
    assert @board.invitations.sole.admin?

    sign_in @member
    share "invited@example.com"
    assert @board.invitations.sole.admin?
  end

  test "a member can't cancel an admin's invite" do
    invitation = @board.invitations.create!(email: "boss@example.com", inviter: @owner, admin_by: @owner)
    sign_in @member
    delete board_board_invitation_url(@board, invitation)
    assert_response :not_found
    assert BoardInvitation.exists?(invitation.id)
  end

  # The role menu starts on Member, so a resend says Member without meaning it.
  test "sharing again just to resend keeps an admin's invite an admin's" do
    @board.invitations.create!(email: "boss@example.com", inviter: @owner, admin_by: @owner)
    sign_in @admin
    assert_emails(1) { share "boss@example.com", role: "member" }
    assert @board.invitations.sole.admin?
  end

  test "an admin changes a pending invite's role in Share" do
    invitation = @board.invitations.create!(email: "boss@example.com", inviter: @owner, admin_by: @owner)
    sign_in @admin
    get share_board_url(@board)
    assert_select "form[action=?] select[name=role] option[selected][value=admin]", board_board_invitation_path(@board, invitation, from_share: true)

    patch board_board_invitation_url(@board, invitation, from_share: true), params: { role: "member" }
    assert_redirected_to share_board_url(@board)
    assert_not invitation.reload.admin?
    patch board_board_invitation_url(@board, invitation), params: { role: "owner" }
    assert_response :bad_request
  end

  test "a member can't change a pending invite's role, nor an admin another board's" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner)
    theirs = boards(:two).invitations.create!(email: "x@example.com", inviter: users(:two))

    [[@member, @board, invitation], [@admin, @board, theirs], [@admin, boards(:two), theirs]].each do |user, board, invite|
      sign_in user
      patch board_board_invitation_url(board, invite), params: { role: "admin" }
      assert_response :not_found
    end
    assert_empty BoardInvitation.where.not(admin_by: nil)
  end

  # Emails aren't verified, so being added by address doesn't use the invite up:
  # only its link shows they're who it was for.
  test "an invite as an admin outlives being added as a member, and still makes them one" do
    invitation = @board.invitations.create!(email: newcomer.email, inviter: @owner, admin_by: @owner)
    sign_in @member
    share newcomer.email
    assert_not row(newcomer).admin?
    assert BoardInvitation.exists?(invitation.id)

    sign_in newcomer
    get accept_invitation_url(invitation.token)
    assert_redirected_to board_url(@board)
    assert_match "admin", flash[:notice]
    assert row(newcomer).admin?
    assert_not BoardInvitation.exists?(invitation.id)
  end

  test "an invite as an admin outlives joining with the board's link" do
    invitation = @board.invitations.create!(email: newcomer.email, inviter: @owner, admin_by: @owner)
    @board.regenerate_invite_link!
    sign_in newcomer
    get join_board_url(@board.invite_token)
    assert_not row(newcomer).admin?
    assert BoardInvitation.exists?(invitation.id)
  end

  test "making someone an admin finishes with their invite as one" do
    @board.invitations.create!(email: @member.email, inviter: @owner, admin_by: @owner)
    sign_in @admin
    change_role @member, "admin"
    assert_empty @board.invitations.reload
  end

  # Whoever holds an invite's link can use it, so one that outlives its sender or
  # the person it was for is a way back in, as an admin even.
  test "someone who's removed can't come back with an invite they sent" do
    sign_in @admin
    share "ada.too@example.com", role: "admin"
    share "adas.friend@example.com"
    others = @board.invitations.create!(email: "kept@example.com", inviter: @owner, admin_by: @owner)

    sign_in @owner
    delete board_board_user_url(@board, row(@admin), from_share: true)
    assert_equal [others], @board.invitations.reload.to_a
    assert_match "invites they sent", flash[:notice]
  end

  test "someone who's removed can't come back with an invite sent to them" do
    invitation = @board.invitations.create!(email: "OLI@example.com", inviter: @owner, admin_by: @owner)
    sign_in @owner
    delete board_board_user_url(@board, row(@other), from_share: true)
    assert_not BoardInvitation.exists?(invitation.id)
    assert_equal "Member removed.", flash[:notice]
  end

  test "an admin who's made a member leaves no admin invites behind" do
    mine   = @board.invitations.create!(email: "x@example.com", inviter: @admin, admin_by: @admin)
    others = @board.invitations.create!(email: "y@example.com", inviter: @owner, admin_by: @owner)
    sign_in @owner
    change_role @admin, "member"
    assert_not mine.reload.admin?
    assert others.reload.admin?
  end

  test "removing whoever sent an invite, or made it an admin's, cancels it" do
    %w[member admin].each do |last_role|
      by_mel = @board.invitations.create!(email: "ada.too@example.com", inviter: @member)
      by_mel.change_role(admin: true, by: @admin)
      by_mel.change_role(admin: false, by: @owner) if last_role == "member"
      leaver = last_role == "member" ? @member : @admin

      sign_in @owner
      delete board_board_user_url(@board, row(leaver), from_share: true)
      assert_not BoardInvitation.exists?(by_mel.id), "#{leaver.name} was removed; the invite was last a #{last_role}'s"
      assert_match "invites they sent", flash[:notice]
      @board.board_users.create!(user: leaver, admin: leaver == @admin)
    end
  end

  test "an admin who's made a member no longer vouches for an invite someone else sent" do
    invitation = @board.invitations.create!(email: "ada.too@example.com", inviter: @member, admin_by: @admin)
    sign_in @owner
    change_role @admin, "member"
    assert_not invitation.reload.admin?
  end

  # They could have copied it, and now they can't add anyone.
  test "making an admin a member on a limited board says the link still works" do
    limit_to_admins
    sign_in @owner
    change_role @admin, "member"
    assert_equal "Ada is now a member.", flash[:notice]

    change_role @admin, "admin"
    @board.regenerate_invite_link!
    change_role @admin, "member"
    assert_match "invite link", flash[:notice]
  end

  test "the board's activity names the admin who made an invite an admin's" do
    in_share, shared_again = %w[kit@example.com pat@example.com].map { |email| @board.invitations.create!(email: email, inviter: @member) }
    sign_in @admin
    patch board_board_invitation_url(@board, in_share), params: { role: "admin" }
    share shared_again.email, role: "admin"
    assert_equal [[@member, @admin]] * 2, [in_share, shared_again].map { |invitation| invitation.reload.then { |i| [i.inviter, i.admin_by] } }

    in_share.accept!(@member)
    assert_equal ["made Mel an admin of this board", @admin], @board.board_activities.last.then { |event| [event.message, event.user] }
  end

  # --- Share open while someone else changes things ---

  OUT_OF_DATE = "That couldn't be done, because this board's members have changed. Here they are now."

  test "Share left open is shown again when what it offers is gone" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner)
    membership = row(@other)
    [invitation, membership].each(&:destroy!)

    sign_in @admin
    [-> { patch board_board_invitation_url(@board, invitation, from_share: true), params: { role: "admin" } },
     -> { delete board_board_invitation_url(@board, invitation, from_share: true) },
     -> { patch board_board_user_url(@board, membership, from_share: true), params: { role: "admin" } },
     -> { delete board_board_user_url(@board, membership, from_share: true) }].each do |attempt|
      attempt.call
      assert_redirected_to share_board_url(@board)
      assert_equal OUT_OF_DATE, flash[:alert]
    end
  end

  test "so is Share left open by someone who can't do that any more" do
    limit_to_admins
    sign_in @member
    [-> { share newcomer.email },
     -> { change_role @other, "admin" },
     -> { post board_invite_link_url(@board, from_share: true) }].each do |attempt|
      attempt.call
      assert_redirected_to share_board_url(@board)
      assert_equal OUT_OF_DATE, flash[:alert]
    end
    assert_nil row(newcomer)
    assert_not row(@other).admin?
    assert_nil @board.reload.invite_token
  end

  # --- at the same moment ---

  test "a link made since the board was read goes when sharing is limited" do
    read_earlier = Board.find(@board.id)
    @board.regenerate_invite_link!
    read_earlier.update!(members_manage_people: false)
    assert_nil @board.reload.invite_token
  end

  # Runs `change` as if it came first while the request in the block waited for its
  # turn: after the request was allowed in, and just before the lock reads the board.
  def meanwhile(change, &request)
    changed = false
    watch = Object.new
    watch.define_singleton_method(:finish) { |*| }
    watch.define_singleton_method(:start) do |_name, _id, payload|
      next if changed || !payload[:sql].include?("FOR NO KEY UPDATE")
      changed = true
      change.call
    end
    ActiveSupport::Notifications.subscribed(watch, "sql.active_record", &request)
    assert changed, "it never took a turn"
  end

  test "a member can't do what sharing being limited has just stopped" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner)
    [-> { post board_invite_link_url(@board) },
     -> { post board_board_users_url(@board), params: { email: newcomer.email } },
     -> { post board_board_users_url(@board), params: { email: "y@example.com" } },
     -> { delete board_board_user_url(@board, row(@other)) },
     -> { delete board_board_invitation_url(@board, invitation) }].each do |attempt|
      @board.update!(members_manage_people: true)
      sign_in @member
      meanwhile(-> { BoardUser.where(user: @member).delete_all }) { attempt.call }
      assert_response :not_found # (which undoes the change too)
    end
    assert_nil @board.reload.invite_token
    assert_nil row(newcomer)
    assert row(@other)
    assert_equal [invitation], @board.invitations.reload.to_a
    assert_equal 0, BoardInviteSend.count, "an invite that wasn't sent used up one of the hour's"
  end

  test "an admin made a member just now can't change roles or invite an admin" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner)
    [-> { patch board_board_user_url(@board, row(@other)), params: { role: "admin" } },
     -> { patch board_board_invitation_url(@board, invitation), params: { role: "admin" } },
     -> { post board_board_users_url(@board), params: { email: "x@example.com", role: "admin" } },
     -> { post board_board_users_url(@board), params: { email: "ada.too@example.com", role: "admin" } },
     -> { post board_board_users_url(@board), params: { email: newcomer.email, role: "admin" } }].each do |attempt|
      sign_in @admin
      meanwhile(-> { BoardUser.where(user: @admin).update_all(admin: false) }) { attempt.call }
      assert_response :not_found
    end
    assert_equal [@admin], @board.board_users.where(admin: true).map(&:user)
    assert_empty BoardInvitation.where.not(admin_by: nil)
    assert_nil row(newcomer)
  end

  test "changing the role of an invite that's just been used says it's gone" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner, admin_by: @owner)
    sign_in @admin
    meanwhile(-> { BoardInvitation.where(id: invitation.id).delete_all }) do
      patch board_board_invitation_url(@board, invitation, from_share: true), params: { role: "member" }
    end
    assert_equal OUT_OF_DATE, flash[:alert]
  end

  test "a link turned off while someone's joining with it doesn't let them in" do
    @board.regenerate_invite_link!
    sign_in newcomer
    meanwhile(-> { Board.where(id: @board.id).update_all(invite_token: nil) }) { get join_board_url(@board.invite_token) }
    assert_nil row(newcomer)
    assert_equal "That invite is no longer valid.", flash[:alert]
  end

  test "an admin made a member just now can't change who adds people" do
    limit_to_admins
    sign_in @admin
    meanwhile(-> { BoardUser.where(user: @admin).update_all(admin: false) }) { allow_members true }
    assert_equal OUT_OF_DATE, flash[:alert]
    assert_not @board.reload.members_manage_people?
  end

  # Two people doing it at once, each holding a board the other is waiting for.
  test "closing an account takes its turns in the same order as anyone else" do
    boards = 3.times.map { |n| @owner.boards.create!(name: "Shared #{n}") } + [@board]
    leaver = newcomer
    boards.sort_by(&:id).reverse_each { |board| board.board_users.create!(user: leaver) }

    turns = []
    watch = ->(*, payload) { turns << payload[:type_casted_binds].first if payload[:sql].include?("FOR NO KEY UPDATE") }
    ActiveSupport::Notifications.subscribed(watch, "sql.active_record") { leaver.deactivate! }
    assert_equal boards.map(&:id).sort, turns
  end

  # Every way off a board waits its turn before anything else is locked, so none
  # can be holding what another is waiting for.
  test "leaving, being removed and closing an account all take a turn first" do
    [-> { row(@member).destroy! }, -> { @other.deactivate! }].each do |leave|
      statements = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { statements << payload[:sql] }, "sql.active_record", &leave)
      turn    = statements.index { |sql| sql.include?("FOR NO KEY UPDATE") }
      removal = statements.index { |sql| sql.start_with?("DELETE FROM \"board_users\"") }
      assert turn && turn < removal
    end
  end

  test "an invite cancelled while it's being opened lets nobody in" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner, admin_by: @owner)
    BoardInvitation.find(invitation.id).destroy!
    assert_not invitation.accept!(newcomer)
    assert_nil row(newcomer)
  end

  test "an invite whose role is changed while it's being opened gives the new one" do
    invitation = @board.invitations.create!(email: "x@example.com", inviter: @owner, admin_by: @owner)
    BoardInvitation.find(invitation.id).update!(admin_by: nil)
    assert invitation.accept!(newcomer)
    assert_not row(newcomer).admin?
  end

  test "changing a role goes by what it is now, not when it was read" do
    read_earlier = row(@member)
    BoardUser.find(read_earlier.id).change_role(admin: true, by: @owner)
    read_earlier.change_role(admin: false, by: @owner)
    assert_not row(@member).admin?
  end

  # --- the Share dialog ---

  def person_row(user) = css_select("li").find { |li| li.text.include?(user.display_name) }

  test "Share gives an admin a role to choose for everyone but the creator" do
    sign_in @admin
    get share_board_url(@board)

    assert_select "form[action=?] select[name=role] option", board_board_users_path(@board, from_share: true), 2
    [@admin, @member, @other].each do |user|
      assert_equal (user == @admin ? "admin" : "member"),
                   person_row(user).at_css("select[name=role] option[selected]")&.[]("value")
    end
    assert_nil person_row(@owner).at_css("select, form")
    assert_match "Admin", person_row(@owner).text
  end

  test "Share shows a member what someone was invited as" do
    @board.invitations.create!(email: "boss@example.com", inviter: @owner, admin_by: @owner)
    sign_in @member
    get share_board_url(@board)
    assert_select "li", text: /boss@example\.com.*Invited as admin/m
  end

  test "Share shows a member the roles, and Remove for members only" do
    sign_in @member
    get share_board_url(@board)

    assert_select "select[name=role]", 0
    assert_match "Admin", person_row(@admin).text
    assert_no_match "Remove", person_row(@admin).text
    assert_match "Remove", person_row(@other).text
    # Their own row leaves the board: a whole page, not this dialog.
    assert_no_match "Remove", person_row(@member).text
    leave = person_row(@member).at_css("form[action='#{leave_board_path(@board)}']")
    assert_equal "_top", leave["data-turbo-frame"]
  end

  test "Share tells a member when only admins can add people" do
    limit_to_admins
    sign_in @member
    get share_board_url(@board)

    assert_select "p", text: "Only this board's admins can add or remove people."
    assert_select "input[type=email]", 0
    assert_no_match "Remove", person_row(@other).text
    assert person_row(@member).at_css("form[action='#{leave_board_path(@board)}']")
  end

  # Postgres hands back an updated row last unless it's told the order.
  test "changing a role doesn't move anyone in the list" do
    sign_in @admin
    names = -> { get share_board_url(@board); css_select("li").map { |li| li.text[/Ada|Mel|Oli/] }.compact }
    before = names.call
    change_role @admin, "admin"
    change_role @member, "admin"
    assert_equal before, names.call
  end

  # --- the settings page ---

  test "the settings page follows the same rules" do
    sign_in @member
    get edit_board_url(@board)
    assert_select "form[action=?]", board_board_users_path(@board)
    removable = css_select("form[action*='board_users/'] input[value=delete]").size
    assert_equal 1, removable, "Oli only: not Ada (an admin), nor yourself"

    limit_to_admins
    get edit_board_url(@board)
    assert_select "form[action*=board_users]", 0
  end

  # --- elsewhere ---

  test "About lists every admin" do
    sign_in @member
    get about_board_url(@board)
    admins = css_select("section").first.text
    assert_match @owner.display_name, admins
    assert_match "Ada", admins
    assert_no_match "Mel", admins
  end

  test "a copy belongs to whoever made it: everyone else comes across as a member" do
    limit_to_admins
    sign_in @member
    post copy_board_url(@board), params: { name: "Mel's copy" }

    copy = Board.find_by!(name: "Mel's copy")
    assert_equal ["Ada", "Oli"], copy.members.map(&:name).sort
    assert_empty copy.board_users.where(admin: true)
    assert_not copy.members_manage_people?
  end

  test "the closed boards page asks once who is an admin, however many boards" do
    close = ->(count) { count.times { |n| @owner.boards.create!(name: "Closed #{n}", closed_at: Time.current).board_users.create!(user: @member, admin: n.even?) } }
    load_page = -> { sign_in @member; count_queries { get closed_boards_url } }

    close.call(2)
    load_page.call
    few = load_page.call
    close.call(6)
    # (each board's creator is still looked up one by one, as before)
    assert_operator load_page.call - few, :<=, 6
  end
end
