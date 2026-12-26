require "test_helper"

# Trello's board-level activity: alongside card events, a board's Activity
# (and the actor's account Activity) shows what happened to the board itself.
# Only the events Trello was seen showing, in its words (checked on trello.com
# 2026-12-23 and 2026-12-24): created this board, renamed this board
# (from …), changed description of this board, added <list> to this board,
# archived list <list>, sent list <list> to the board, added <member> to this
# board, closed this board, re-opened this board. Trello records list renames,
# list moves and
# list colours but does not show them, so neither does TeamSync.
class BoardActivityEventsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "board_events@example.com", password: "password", name: "Robin Owner")
    @board = @user.boards.create!(name: "Events Board")
    sign_in @user
  end

  def board_events(board = @board)
    Activity.where(board: board, card_id: nil).order(:id)
  end

  # --- what gets logged ---

  test "creating a board logs created this board, and invited members as added" do
    friend = User.create!(email: "events_friend@example.com", password: "password", name: "Sam Friend")

    post boards_url, params: { board: { name: "Fresh Board" }, emails: friend.email }

    board = Board.find_by!(name: "Fresh Board")
    assert_equal [["created_board", nil], ["added_member", "Sam Friend"]],
                 board_events(board).pluck(:action, :description)
    assert board_events(board).all? { |a| a.user == @user }
  end

  test "copying a board logs created this board on the copy" do
    post copy_board_url(@board), params: { name: "Events Copy" }

    copy = Board.find_by!(name: "Events Copy")
    assert_equal ["created_board"], board_events(copy).pluck(:action)
  end

  test "renaming a board inline logs the old name, and an unchanged or rejected name logs nothing" do
    patch board_url(@board, inline: true), params: { board: { name: "Renamed Board" } }, as: :turbo_stream
    assert_equal [["renamed_board", "Events Board"]], board_events.pluck(:action, :description)

    patch board_url(@board, inline: true), params: { board: { name: "Renamed Board" } }, as: :turbo_stream
    patch board_url(@board, inline: true), params: { board: { name: "" } }, as: :turbo_stream
    assert_equal 1, board_events.count
  end

  test "renaming a board from its settings page logs it too" do
    patch board_url(@board), params: { board: { name: "Settings Name" } }

    assert_equal [["renamed_board", "Events Board"]], board_events.pluck(:action, :description)
  end

  test "editing About this board logs changed description, unless it didn't change" do
    patch board_url(@board), params: { about: "1", board: { description: "Plans" } }
    patch board_url(@board), params: { about: "1", board: { description: "Plans" } }

    assert_equal ["changed_board_description"], board_events.pluck(:action)
  end

  test "saving an empty About form on a board with no description logs nothing" do
    assert_nil @board.description

    patch board_url(@board), params: { about: "1", board: { description: "" } }

    assert_empty board_events
  end

  test "adding a list logs added <list> to this board" do
    post board_lists_url(@board), params: { list: { name: "Review" } }, as: :turbo_stream

    assert_equal [["added_list", "Review"]], board_events.pluck(:action, :description)
  end

  test "copying a list logs the copy as added to this board" do
    list = @board.lists.create!(name: "Doing", position: 1)

    post copy_list_url(list), params: { name: "Doing again" }, as: :turbo_stream

    assert_equal [["added_list", "Doing again"]], board_events.pluck(:action, :description)
  end

  test "archiving a list logs archived list <list>" do
    list = @board.lists.create!(name: "Old stuff", position: 1)

    patch archive_list_url(list), as: :turbo_stream

    assert_equal [["archived_list", "Old stuff"]], board_events.pluck(:action, :description)
  end

  test "sending an archived list back to the board logs sent list <list> to the board" do
    list = @board.lists.create!(name: "Old stuff", position: 1)
    list.archive!

    patch unarchive_list_url(list, from_archive: 1)

    assert_equal [["restored_list", "Old stuff"]], board_events.pluck(:action, :description)
  end

  test "closing and reopening a board logs both" do
    patch close_board_url(@board)
    patch reopen_board_url(@board)

    assert_equal %w[closed_board reopened_board], board_events.pluck(:action)
  end

  # A stale tab (or a replayed submit) can ask again for what already
  # happened: nothing changes and nothing is logged twice.
  test "archiving an already archived list logs nothing more" do
    list = @board.lists.create!(name: "Old stuff", position: 1)

    patch archive_list_url(list), as: :turbo_stream
    patch archive_list_url(list), as: :turbo_stream

    assert_equal ["archived_list"], board_events.pluck(:action)
  end

  test "sending back a list that's already on the board logs nothing and leaves it where it is" do
    first = @board.lists.create!(name: "First", position: 1)
    list = @board.lists.create!(name: "Old stuff", position: 2)
    list.archive!

    patch unarchive_list_url(list, from_archive: 1)
    list.reload.insert_at(1)
    patch unarchive_list_url(list, from_archive: 1)

    assert_equal ["restored_list"], board_events.pluck(:action)
    assert_equal [list.id, first.id], @board.lists.reload.map(&:id)
  end

  test "closing a closed board or reopening an open one logs nothing more" do
    patch close_board_url(@board)
    patch close_board_url(@board)
    patch reopen_board_url(@board)
    patch reopen_board_url(@board)

    assert_equal %w[closed_board reopened_board], board_events.pluck(:action)
  end

  test "adding a member logs added <member> to this board, once" do
    friend = User.create!(email: "events_member@example.com", password: "password", name: "Kit Member")

    post board_board_users_url(@board), params: { email: friend.email }
    post board_board_users_url(@board), params: { email: friend.email }

    assert_equal [["added_member", "Kit Member"]], board_events.pluck(:action, :description)
  end

  test "Trello hides list renames and moves, so they log nothing" do
    list = @board.lists.create!(name: "Name", position: 1)
    @board.lists.create!(name: "Other", position: 2)

    patch list_url(list), params: { list: { name: "New name" } }
    patch move_list_url(list), params: { list: { position: 2 } }, as: :json

    assert_empty board_events
  end

  # --- where it shows ---

  test "the board's Activity shows board events in Trello's words, and Comments hides them" do
    list = @board.lists.create!(name: "Review", position: 1)
    @board.log_activity(@user, "created_board")
    @board.log_activity(@user, "renamed_board", "Old Name")
    @board.log_activity(@user, "changed_board_description")
    @board.log_activity(@user, "added_list", "Review")
    @board.log_activity(@user, "archived_list", "Review")
    @board.log_activity(@user, "added_member", "Sam Friend")
    @board.log_activity(@user, "restored_list", "Review")
    @board.log_activity(@user, "closed_board")
    @board.log_activity(@user, "reopened_board")

    get activity_board_url(@board)

    assert_response :success
    body = response.body
    assert_match "created this board", body
    assert_match "renamed this board (from Old Name)", body
    assert_match "changed description of this board", body
    assert_match "added Review to this board", body
    assert_match "archived list Review", body
    assert_match "added Sam Friend to this board", body
    assert_match "sent list Review to the board", body
    assert_match "closed this board", body
    assert_match "re-opened this board", body
    assert_select "[data-activity-row]", 9

    get activity_board_url(@board, filter: "comments")
    assert_no_match "created this board", response.body
  end

  test "another board's events stay off this board's Activity" do
    other = @user.boards.create!(name: "Elsewhere")
    other.log_activity(@user, "added_list", "Not here")

    get activity_board_url(@board)

    assert_no_match "Not here", response.body
  end

  test "the account Activity shows your board events, naming the board" do
    @board.log_activity(@user, "added_list", "Review")

    get account_activity_url

    assert_response :success
    assert_match "added Review to this board", response.body
    assert_match "Events Board", response.body
  end

  test "the account Activity leaves out board events on boards you can no longer open" do
    stranger = User.create!(email: "events_stranger@example.com", password: "password")
    gone = stranger.boards.create!(name: "Gone Board")
    gone.log_activity(@user, "added_list", "Secret list")
    closed = @user.boards.create!(name: "Closed Board")
    closed.log_activity(@user, "added_list", "Closed list")
    closed.close!

    get account_activity_url

    assert_no_match "Secret list", response.body
    assert_no_match "Closed list", response.body
  end

  test "the account Activity never shows someone else's board events" do
    friend = User.create!(email: "events_other@example.com", password: "password")
    @board.board_users.create!(user: friend)
    @board.log_activity(friend, "added_list", "Their list")

    get account_activity_url

    assert_no_match "Their list", response.body
  end

  test "deleting a board deletes its board events" do
    @board.log_activity(@user, "created_board")
    @board.close!

    assert_difference -> { Activity.count }, -1 do
      delete board_url(@board)
    end
  end

  # --- query counts (see count_queries in test_helper) ---

  test "board Activity query count stays flat as board events grow" do
    assert_equal board_feed_queries(5), board_feed_queries(10)
  end

  test "account Activity query count stays flat as board events grow" do
    assert_equal account_feed_queries(5), account_feed_queries(10)
  end

  private

  def board_feed_queries(n)
    user = User.create!(email: "events_perf_#{n}@example.com", password: "password")
    board = user.boards.create!(name: "Perf #{n}")
    n.times { |i| board.log_activity(user, "added_list", "List #{i}") }
    sign_in user
    count_queries { get activity_board_url(board) }
  end

  def account_feed_queries(n)
    user = User.create!(email: "events_acct_#{n}@example.com", password: "password")
    n.times do |i|
      board = user.boards.create!(name: "Acct #{n} #{i}")
      board.log_activity(user, "added_list", "List #{i}")
    end
    sign_in user
    count_queries { get account_activity_url }
  end
end
