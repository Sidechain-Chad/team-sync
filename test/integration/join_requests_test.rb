require "test_helper"

# Trello's Join requests: whoever opens a board they aren't on can ask to join it,
# and its admins add them, as an admin or a member, or decline, in Share.
class JoinRequestsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper
  include ActiveJob::TestHelper

  OUT_OF_DATE = BoardSharing::OUT_OF_DATE
  ASKED = "If that board exists, its admins have been asked. You'll get a notification if they add you."
  LIMITED = "You've asked to join a lot of boards in the last hour. Try again later."

  setup do
    @owner = users(:one)
    @board = @owner.boards.create!(name: "Secret Plans")
    @admin  = person("Ada")
    @member = person("Mel")
    @asker  = person("Kit")
    @board.board_users.create!(user: @admin, admin: true)
    @board.board_users.create!(user: @member)
    @missing_id = Board.maximum(:id) + 1000
  end

  def person(name)
    User.create!(email: "#{name.downcase}@example.com", password: "password", name: name)
  end

  def ask(board = @board, by: @asker)
    sign_in by
    perform_enqueued_jobs { post board_join_requests_url(board) }
  end

  def asked(board = @board, by: @asker) = JoinRequest.find_by(board: board, user: by)
  def add(join_request, role = "member")
    patch board_join_request_url(@board, join_request, from_share: true), params: { role: role }
  end
  def decline(join_request) = delete(board_join_request_url(@board, join_request, from_share: true))
  def row(user) = @board.board_users.find_by(user: user)
  def told(user) = user.notifications.where(action: "asked_to_join")

  # --- asking ---

  test "a board you aren't on, and one that doesn't exist, are the same page" do
    pages = [@board.id, @missing_id].map do |id|
      sign_in @asker
      get board_url(id)
      assert_response :not_found
      assert_select "form[action=?]", board_join_requests_path(id)
      response.body.gsub(id.to_s, "ID")
    end
    assert_equal(*pages)
    assert_no_match "Secret Plans", pages.first
  end

  test "asking gets the same answer either way, and leaves the page the same" do
    answers = [@board.id, @missing_id].map do |id|
      ask(id)
      answer = [response.status, response.location, flash.to_h]
      get board_url(id)
      answer + [response.status, response.body.gsub(id.to_s, "ID")]
    end
    assert_equal(*answers)
    assert_equal ASKED, answers.first[2]["notice"]
    assert_equal [@board], JoinRequest.all.map(&:board)
  end

  # Or how long it took would say.
  test "asking does the same work either way until it's answered" do
    work = [@board.id, @missing_id].map do |id|
      reset!
      sign_in User.find(@asker.id)
      queries = nil
      assert_enqueued_jobs(1) { queries = count_queries { post board_join_requests_url(id) } }
      queries
    end
    assert_equal(*work)
    assert_empty JoinRequest.all
  end

  test "the board's admins are told, and nobody else" do
    ask
    assert_equal [@owner, @admin].sort_by(&:id), Notification.where(action: "asked_to_join").map(&:recipient).sort_by(&:id)
    note = told(@admin).sole
    assert_equal [@board, @asker], [note.notifiable, note.actor]

    sign_in @admin
    get notifications_url
    assert_match "asked to join this board", response.body
    get read_notification_url(note)
    assert_redirected_to board_url(@board, share: 1) # where it's answered
    follow_redirect!
    assert_select "turbo-frame#modal[src=?]", share_board_path(@board)
  end

  test "an admin who's turned these off, or closed their account, isn't told" do
    @owner.update!(notification_preferences: { "asked_to_join" => false })
    @admin.update_columns(deactivated_at: Time.current)
    ask
    assert asked
    assert_empty Notification.where(action: "asked_to_join")
  end

  test "asking again while it's waiting changes nothing" do
    2.times { ask }
    assert_equal ASKED, flash[:notice]
    assert_equal 1, JoinRequest.count
    assert_equal 1, told(@owner).count
  end

  test "someone who's already on the board is taken to it" do
    [@owner, @admin, @member].each do |user|
      ask(by: user)
      assert_redirected_to board_url(@board)
    end
    assert_empty JoinRequest.all
  end

  test "someone added while they were asking has nothing left waiting" do
    meanwhile(-> { BoardUser.insert!({ board_id: @board.id, user_id: @asker.id }) }) { ask }
    assert_nil asked
    assert_empty Notification.where(action: "asked_to_join")
  end

  # Or it would say which of them exist.
  test "every ask counts towards the hour's, whether or not there's a board" do
    (JoinRequestAttempt::HOURLY_LIMIT - 1).times { |n| ask(@missing_id + n) }
    ask
    assert_equal ASKED, flash[:notice]
    follow_redirect! # shows it, so it isn't still there next time

    others = [@owner.boards.create!(name: "Another"), @missing_id].map do |board|
      ask(board)
      [response.location, flash.to_h].tap { follow_redirect! }
    end
    assert_equal(*others)
    assert_equal LIMITED, others.first[1]["alert"]
    assert_equal [@board], JoinRequest.all.map(&:board)

    travel 61.minutes do
      ask(Board.find_by!(name: "Another"))
      assert_equal ASKED, flash[:notice]
    end
  end

  test "signed out, both the page and asking want you to sign in" do
    get board_url(@board)
    assert_redirected_to new_user_session_url
    post board_join_requests_url(@board)
    assert_redirected_to new_user_session_url
    assert_empty JoinRequest.all
  end

  test "an address that isn't a number is the same page too" do
    ["nonsense", "9" * 30].each do |id|
      sign_in @asker
      get board_url(id)
      assert_response :not_found
      post board_join_requests_url(id)
      assert_equal ASKED, flash[:notice]
    end
  end

  # --- answering ---

  test "Share lists them for admins" do
    ask
    sign_in @admin
    get share_board_url(@board)
    assert_select "h3", text: "Join requests"
    assert_select "li", text: /Kit\s+kit@example.com/

    sign_in @member
    get share_board_url(@board)
    assert_select "h3", text: "Join requests", count: 0
    assert_no_match "kit@example.com", response.body
  end

  test "an admin adds them as a member or an admin" do
    BoardUser::ROLES.each do |role, admin|
      ask
      sign_in @admin
      add asked, role
      assert_redirected_to share_board_url(@board)
      assert_equal "Kit added to the board#{" as an admin" if admin}.", flash[:notice]
      assert_equal admin, row(@asker).admin?
      assert_nil asked
      assert_equal ["added_to_board", @admin], @asker.notifications.last.then { |note| [note.action, note.actor] }
      assert_equal ["added_member", "Kit"], @board.board_activities.last.then { |event| [event.action, event.description] }
      row(@asker).destroy!
    end
  end

  test "an admin declines, which they aren't told, and they can ask again" do
    ask
    sign_in @admin
    decline asked
    assert_redirected_to share_board_url(@board)
    assert_equal "Kit's request was declined.", flash[:notice]
    assert_nil row(@asker)
    assert_nil asked
    assert_empty @asker.notifications

    ask
    assert asked
    assert_equal 1, told(@owner).count
  end

  test "once it's answered, no admin is told about it any more" do
    { "added" => -> { add asked }, "declined" => -> { decline asked } }.each do |what, answer|
      ask
      sign_in @admin
      badges = capture_broadcasts(Turbo::StreamsChannel.send(:stream_name_from, @owner)) { answer.call }
      assert_empty Notification.where(action: "asked_to_join"), what
      assert_equal 1, badges.size, "the owner's count wasn't put right when it was #{what}"
      row(@asker)&.destroy!
    end
  end

  test "only the board's admins can answer" do
    ask
    [@member, @asker, users(:two)].each do |user|
      sign_in user
      patch board_join_request_url(@board, asked), params: { role: "admin" }
      assert_response :not_found
      sign_in user
      delete board_join_request_url(@board, asked)
      assert_response :not_found
    end
    assert asked
    assert_nil row(@asker)
  end

  test "a request is only answered through its own board" do
    other = users(:two).boards.create!(name: "Elsewhere")
    ask(other)
    sign_in @admin
    patch board_join_request_url(@board, asked(other)), params: { role: "member" }
    assert_response :not_found
    sign_in @admin
    delete board_join_request_url(@board, asked(other))
    assert_response :not_found
    assert asked(other)
    assert_nil row(@asker)
  end

  test "a role that isn't one is refused" do
    ask
    sign_in @admin
    add asked, "owner"
    assert_response :bad_request
    assert asked
  end

  test "one that another admin has answered says so" do
    ask
    answered = asked
    sign_in @owner
    decline answered
    [-> { add answered }, -> { decline answered }].each do |late|
      late.call
      assert_redirected_to share_board_url(@board)
      assert_equal OUT_OF_DATE, flash[:alert]
    end
    assert_nil row(@asker)
  end

  test "an admin made a member just now can't answer" do
    ask
    [-> { add asked, "admin" }, -> { decline asked }].each do |answer|
      sign_in @admin
      meanwhile(-> { BoardUser.where(user: @admin).update_all(admin: false) }, &answer)
      assert_equal OUT_OF_DATE, flash[:alert]
      assert asked
    end
    assert_nil row(@asker)
  end

  # --- getting on or off the board some other way ---

  test "being added any other way answers it" do
    invitation = @board.invitations.create!(email: "someone@example.com", inviter: @owner)
    @board.regenerate_invite_link!
    { "shared with" => -> { sign_in @member; post board_board_users_url(@board), params: { email: @asker.email } },
      "the invite link" => -> { sign_in @asker; get join_board_url(@board.invite_token) },
      "an invite" => -> { sign_in @asker; get accept_invitation_url(invitation.token) } }.each do |what, join|
      ask
      join.call
      assert row(@asker), what
      assert_nil asked, what
      assert_empty Notification.where(action: "asked_to_join"), what
      row(@asker).destroy!
    end
  end

  test "closing your account takes your requests with it" do
    ask
    @asker.deactivate!
    assert_empty JoinRequest.all
    assert_empty Notification.where(action: "asked_to_join")
  end

  test "deleting a board deletes its requests" do
    ask
    @board.destroy!
    assert_empty JoinRequest.all
  end

  test "an admin who's made a member has nothing left to answer" do
    ask
    badges = capture_broadcasts(Turbo::StreamsChannel.send(:stream_name_from, @admin)) do
      row(@admin).change_role(admin: false, by: @owner)
    end
    assert_empty told(@admin)
    assert_equal 1, badges.size
    assert_equal 1, told(@owner).count
  end

  # --- at the same moment ---

  # Otherwise an answer could come between the two, and find nothing to clear up.
  test "admins are told in the same turn as the request is made" do
    statements = []
    watch = ->(*, payload) { statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(watch, "sql.active_record") { @board.ask_to_join(@asker) }
    made = statements.index { |sql| sql.start_with?("INSERT INTO \"join_requests\"") }
    told = statements.rindex { |sql| sql.start_with?("INSERT INTO \"notifications\"") }
    assert_empty statements[made..told].grep(/RELEASE SAVEPOINT|COMMIT/), "the turn was over before they were told"
  end

  test "someone who closes their account while they're being added isn't" do
    ask
    sign_in @admin
    meanwhile(-> { User.where(id: @asker.id).update_all(deactivated_at: Time.current) }) { add asked }
    assert_equal OUT_OF_DATE, flash[:alert]
    assert_nil row(@asker)
  end

  test "a closed account can't ask" do
    @asker.deactivate!
    @board.ask_to_join(@asker)
    assert_nil asked
  end

  # Two people closing their accounts at once, each having asked to join a board
  # the other is an admin of.
  test "closing an account takes every turn it needs first, in order" do
    wanted = @owner.boards.create!(name: "Wanted")
    wanted.ask_to_join(@member)

    statements = []
    watch = ->(*, payload) { statements << payload if payload[:sql].match?(/FOR NO KEY UPDATE|^DELETE/) }
    ActiveSupport::Notifications.subscribed(watch, "sql.active_record") { @member.deactivate! }
    first = statements.first
    assert_match(/ORDER BY "boards"."id" ASC FOR NO KEY UPDATE/, first[:sql])
    assert_equal [@board.id, wanted.id].sort, first[:type_casted_binds].sort
  end

  # The admins' notifications name them, and would otherwise stop it, which would
  # also say that there is such a board.
  test "someone who's waiting for an answer can delete their account" do
    ask
    boards(:two).board_users.create!(user: @asker)
    badges = nil
    statements = []
    watch = ->(*, payload) { statements << payload[:sql] if payload[:sql].match?(/FOR (NO KEY )?UPDATE|^DELETE/) }
    sign_in @asker
    ActiveSupport::Notifications.subscribed(watch, "sql.active_record") do
      badges = capture_broadcasts(Turbo::StreamsChannel.send(:stream_name_from, @admin)) { delete user_registration_url }
    end
    assert_redirected_to new_user_session_url
    assert_not User.exists?(@asker.id)
    assert_empty JoinRequest.all
    assert_empty told(@admin)
    assert_equal 1, badges.size
    # The boards first, and their own row not until they're off them (Notification.deliver).
    assert_match(/FROM "boards".*FOR NO KEY UPDATE/, statements.first)
    left = statements.index { |sql| sql.start_with?('DELETE FROM "board_users"') }
    held = statements.index { |sql| sql.match?(/FROM "users".*FOR UPDATE/) }
    assert left < held
  end

  # By the database, so one that's being added as they delete their account goes too.
  test "deleting an account deletes its asking log" do
    JoinRequestAttempt.reserve(@asker)
    User.where(id: @asker.id).delete_all
    assert_empty JoinRequestAttempt.all
  end

  # The notice is kept in a cookie, which holds 4 KB.
  test "someone with a very long name can be answered" do
    @asker.update!(name: "Kit" * 2000)
    ask
    sign_in @admin
    decline asked
    assert_redirected_to share_board_url(@board)
    assert_match "request was declined", flash[:notice]

    ask
    sign_in @admin
    add asked
    assert_redirected_to share_board_url(@board)
    assert_match "added to the board", flash[:notice]
  end

  test "a board that's being deleted can't be asked for" do
    lone = @owner.boards.create!(name: "Lone")
    statements = []
    watch = ->(*, payload) { statements << payload[:sql] if payload[:sql].match?(/FOR NO KEY UPDATE|^DELETE/) }
    ActiveSupport::Notifications.subscribed(watch, "sql.active_record") { lone.destroy! }
    assert_match "FOR NO KEY UPDATE", statements.first

    late = Board.find(@board.id)
    @board.destroy!
    assert_nil late.ask_to_join(@asker)
  end

  # As with the rest of Share (Trello): who's on a closed board can still change.
  test "a closed board can be asked for, and answers" do
    @board.close!
    ask
    assert_equal ASKED, flash[:notice]
    sign_in @admin
    add asked
    assert row(@asker)
  end

  test "Share doesn't take more queries for more requests" do
    counts = [2, 4].map do |waiting|
      waiting.times { |n| @board.join_requests.create!(user: person("Asker#{waiting}x#{n}")) }
      reset! # a second page in one session takes an extra query
      sign_in User.find(@admin.id) # with nothing loaded yet
      count_queries { get share_board_url(@board) }
    end
    assert_equal(*counts)
  end
end
