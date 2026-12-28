require "test_helper"

class BoardsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  setup do
    # Real avatar/cover attaches in this file trigger Active Storage's
    # analyze/transform jobs via after_commit (Rails' transactional test
    # fixtures fire commit callbacks even though the transaction rolls
    # back). This app's default :async adapter would actually run those
    # jobs in background threads that can't see the not-really-committed
    # row, retrying/blocking — the :test adapter just queues them instead.
    @old_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test

    @user = User.create!(email: "board_test@example.com", password: "password")
    @board = @user.boards.create!(name: "Test Board")
    sign_in @user
  end

  teardown do
    ActiveJob::Base.queue_adapter = @old_queue_adapter
  end

  # --- Trello-style header: inline rename and the Share dialog ---

  test "the board name renames inline through the title frame" do
    patch board_url(@board, inline: true), params: { board: { name: "Renamed" } }, as: :turbo_stream

    assert_response :success
    assert_match(/target="title_board_#{@board.id}"/, response.body)
    assert_equal "Renamed", @board.reload.name
  end

  test "a blank inline rename is refused and the old name kept" do
    patch board_url(@board, inline: true), params: { board: { name: " " } }, as: :turbo_stream

    assert_response :success
    assert_equal "Test Board", @board.reload.name
  end

  # One request per test: sign_in only covers the next request, and a 404
  # doesn't write the session cookie, so a second request would be signed out.
  test "edit_title is 404 on a board you can't see" do
    get edit_title_board_url(boards(:two))
    assert_response :not_found
  end

  test "share is 404 on a board you can't see" do
    get share_board_url(boards(:two))
    assert_response :not_found
  end

  test "an inline rename is 404 on a board you can't see" do
    patch board_url(boards(:two), inline: true), params: { board: { name: "Nope" } }, as: :turbo_stream
    assert_response :not_found
    assert_not_equal "Nope", boards(:two).reload.name
  end

  test "should toggle favorite via patch" do
    assert_difference "BoardFavorite.count", 1 do
      patch toggle_favorite_board_url(@board), as: :turbo_stream
    end
    assert_response :success
    assert @board.favorited_by?(@user)

    assert_difference "BoardFavorite.count", -1 do
      patch toggle_favorite_board_url(@board), as: :turbo_stream
    end
    assert_response :success
    assert_not @board.favorited_by?(@user)
  end

  test "toggle_favorite response replaces the star button, starred section, and sidebar starred list" do
    patch toggle_favorite_board_url(@board), as: :turbo_stream

    assert_response :success
    assert_match(/turbo-stream action="replace" targets=".board-star-#{@board.id}"/, response.body)
    assert_match(/turbo-stream action="replace" target="starred_section"/, response.body)
    assert_match(/turbo-stream action="replace" target="starred_sidebar_list"/, response.body)
    assert_match @board.name, response.body
  end

  test "unstarring the last starred board renders the empty starred-section placeholder" do
    patch toggle_favorite_board_url(@board), as: :turbo_stream
    assert @board.reload.favorited_by?(@user)

    patch toggle_favorite_board_url(@board), as: :turbo_stream

    assert_response :success
    assert_match(/turbo-stream action="replace" target="starred_section"/, response.body)
    assert_no_match "fa-star text-yellow-400", response.body
  end

  # --- #toggle_watch (board-level) ---

  test "should toggle board watch via patch" do
    assert_difference "BoardWatcher.count", 1 do
      patch toggle_watch_board_url(@board), as: :turbo_stream
    end
    assert_response :success
    assert @board.watched_by?(@user)

    assert_difference "BoardWatcher.count", -1 do
      patch toggle_watch_board_url(@board), as: :turbo_stream
    end
    assert_response :success
    assert_not @board.watched_by?(@user)
  end

  # Double-click race on Watch board; see the list Watch test in
  # ListsControllerTest for the two places it can be caught.
  [2, 3].each do |lookup|
    test "a double-click on board Watch keeps one watch (race at lookup #{lookup})" do
      # Fixtures: the racing connection can't see rows this test created.
      board = boards(:one)
      owner = users(:one)
      sign_in owner
      race_insert("board_watchers", { board_id: board.id, user_id: owner.id }, after_lookup: lookup) do
        patch toggle_watch_board_url(board), as: :turbo_stream
      end

      assert_response :success
      assert_equal 1, BoardWatcher.where(board: board, user: owner).count
    end
  end

  test "toggle_watch response replaces only the watch menu item" do
    patch toggle_watch_board_url(@board), as: :turbo_stream

    assert_response :success
    assert_match(/turbo-stream action="replace" target="#{ActionView::RecordIdentifier.dom_id(@board, :watch_menu_item)}"/, response.body)
    assert_match "Stop watching", response.body
  end

  test "toggle_watch a second time renders Watch board again" do
    patch toggle_watch_board_url(@board), as: :turbo_stream
    patch toggle_watch_board_url(@board), as: :turbo_stream

    assert_response :success
    assert_match "Watch board", response.body
  end

  # Per-user state — same reasoning as CardsController#toggle_watch: the boards
  # index isn't a broadcast target either, but the board's own show page IS
  # subscribed to its Turbo stream, so this proves toggling doesn't leak there.
  test "toggle_watch broadcasts NOTHING to the board stream" do
    stream = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream) do
      patch toggle_watch_board_url(@board), as: :turbo_stream
    end

    assert_empty broadcasts,
                 "watching is per-user state — broadcasting it would show one user's state to every viewer"
  end

  test "toggle_watch is scoped: a user without board access cannot watch it and 404s" do
    other = boards(:two) # owned by users(:two); @user has no access

    assert_no_difference "BoardWatcher.count" do
      patch toggle_watch_board_url(other), as: :turbo_stream
    end
    assert_response :not_found
  end

  test "a board member (not just the owner) can watch a board" do
    member = User.create!(email: "board-watch-member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    assert_difference "BoardWatcher.count", 1 do
      patch toggle_watch_board_url(@board), as: :turbo_stream
    end
    assert_response :success
    assert @board.watched_by?(member)
  end

  test "a plain GET of the board page never carries the one-shot completion pop, even with completed cards present" do
    list = @board.lists.create!(name: "List", position: 1)
    list.cards.create!(title: "Done already", completed: true)

    get board_url(@board)

    assert_response :success
    assert_no_match(/animate-complete-pop/, response.body)
  end

  # --- Trello's board menu > Print, export, and share (2026-12-21) ---

  test "the board menu's Print, export, and share screen has the link, Print and Export as JSON" do
    get board_url(@board)

    assert_select "button[data-menu-screens-screen-param=export]", text: /Print, export, and share/
    assert_select "[data-name=export]" do
      assert_select "input[readonly][value=?]", board_url(@board)
      assert_select "button[data-action~='click->copy-link#copy']", text: "Copy"
      assert_select "button[data-action~='click->print#print']", text: "Print"
      assert_select "a[href=?][download]", export_board_path(@board, format: :json), text: "Export as JSON"
    end
  end

  test "Export as JSON downloads the board with its lists, cards, labels, checklists and comments" do
    @user.update!(name: "Exporter")
    @board.update!(description: "About it")
    label = @board.labels.create!(color: "red", name: "Hot")
    list = @board.lists.create!(name: "Doing", position: 1)
    card = list.cards.create!(title: "Exported card", position: 1, description: "Body", due_date: 2.days.from_now)
    card.labels << label
    card.members << @user
    card.checklists.create!(title: "Steps").checklist_items.create!(content: "Do it", completed: true)
    card.comments.create!(user: @user, content: "Nice")
    list.cards.create!(title: "Old card", position: 2, archived_at: 1.day.ago)

    get export_board_url(@board, format: :json)

    assert_response :success
    assert_match "attachment", response.headers["Content-Disposition"]
    assert_match ".json", response.headers["Content-Disposition"]
    data = JSON.parse(response.body)
    assert_equal "Test Board", data["name"]
    assert_equal "About it", data["description"]
    assert_includes data["lists"].map { |l| l["name"] }, "Doing"
    exported = data["cards"].find { |c| c["name"] == "Exported card" }
    assert_equal "Body", exported["description"]
    assert_equal [label.id], exported["label_ids"]
    assert_equal [@user.id], exported["member_ids"]
    assert_equal "Steps", exported["checklists"].first["name"]
    assert_equal [{ "name" => "Do it", "complete" => true }], exported["checklists"].first["items"].map { |i| i.slice("name", "complete") }
    assert_equal "Nice", exported["comments"].first["text"]
    assert data["cards"].find { |c| c["name"] == "Old card" }["archived"]
    assert_includes data["labels"].map { |l| l.slice("id", "name", "color") }, { "id" => label.id, "name" => "Hot", "color" => "red" }
    assert_equal "Exporter", data["members"].find { |m| m["id"] == @user.id }["name"]
    assert_no_match @user.email, response.body, "no email addresses in the export"
  end

  test "exporting another user's board is a 404" do
    other = User.create!(email: "export_stranger@example.com", password: "password").boards.create!(name: "Theirs")
    get export_board_url(other, format: :json)
    assert_response :not_found
  end

  test "the export's query count stays flat as cards grow" do
    counts = [3, 9].map do |n|
      user = User.create!(email: "export_perf_#{n}@example.com", password: "password", name: "P")
      board = user.boards.create!(name: "Perf")
      list = board.lists.create!(name: "L", position: 1)
      label = board.labels.create!(color: "red")
      n.times do |i|
        card = list.cards.create!(title: "C#{i}", position: i + 1)
        card.labels << label
        card.members << user
        card.checklists.create!(title: "S").checklist_items.create!(content: "x")
        card.comments.create!(user: user, content: "c")
      end
      sign_in user
      count = count_queries { get export_board_url(board, format: :json) }
      assert_response :success
      count
    end
    assert_equal counts.first, counts.last, "export queries must not grow with cards (N+1)"
  end

  # --- Trello's board menu > About this board (2026-12-21) ---

  test "the board menu has About this board, loading its panel lazily" do
    get board_url(@board)
    assert_select "button[data-menu-screens-screen-param=about]", text: /About this board/
    assert_select "turbo-frame#board_about[src=?][loading=lazy]", about_board_path(@board)
  end

  test "About shows the board admin and the description, or Trello's prompt for one" do
    @user.update!(name: "Owner Person")
    get about_board_url(@board)

    assert_select "turbo-frame#board_about" do
      assert_select "*", text: "Board admins"
      assert_select "*", text: /Owner Person/
      assert_select "*", text: /Add a description so everyone knows what this board is for/
      assert_select "a[href=?]", about_board_path(@board, edit: 1)
    end

    @board.update!(description: "Where launches get planned.\nOne card per task.")
    get about_board_url(@board)
    assert_select "turbo-frame#board_about p", text: /Where launches get planned\./
    assert_select "turbo-frame#board_about p br"
  end

  test "editing the description happens in the panel and saving returns to it" do
    get about_board_url(@board, edit: 1)
    assert_select "turbo-frame#board_about form[action=?] textarea[name=?]", board_path(@board), "board[description]"
    assert_select "turbo-frame#board_about input[type=hidden][name=about][value=1]"
    assert_select "a[href=?]", about_board_path(@board), text: "Cancel"

    patch board_url(@board), params: { about: "1", board: { description: "<script>x</script>Plans" } }
    assert_redirected_to about_board_path(@board)
    assert_equal "<script>x</script>Plans", @board.reload.description

    get about_board_url(@board)
    assert_no_match "<script>x</script>", response.body
  end

  test "another board's About panel is a 404" do
    get about_board_url(User.create!(email: "about_stranger@example.com", password: "password").boards.create!(name: "No"))
    assert_response :not_found
  end

  # --- Trello's board menu > Settings (2026-12-21) ---

  test "the board menu's Settings screen has Trello's two switches, on by default" do
    get board_url(@board)

    assert_select "button[data-menu-screens-screen-param=settings]", text: /Settings/
    assert_select "[data-name=settings] form[action=?]", board_path(@board) do
      assert_select "input[type=checkbox][role=switch][name=?][checked]", "board[show_complete_status]"
      assert_select "input[type=checkbox][role=switch][name=?][checked]", "board[card_covers]"
    end
  end

  test "turning off complete status takes the completion circle off the board's tiles" do
    list = @board.lists.create!(name: "L", position: 1)
    list.cards.create!(title: "Open one", position: 1)
    list.cards.create!(title: "Done one", position: 2, completed: true)

    get board_url(@board)
    assert_select "#board_lists button[aria-label=?]", "Mark complete"
    assert_select "#board_lists button[aria-label=?]", "Mark incomplete"

    @board.update!(show_complete_status: false)
    get board_url(@board)
    assert_select "#board_lists button[aria-label=?]", "Mark complete", count: 0
    assert_select "#board_lists button[aria-label=?]", "Mark incomplete", count: 0
  end

  test "turning off card covers takes covers off the board's tiles" do
    list = @board.lists.create!(name: "L", position: 1)
    list.cards.create!(title: "Coloured", position: 1, cover_color: "green")

    get board_url(@board)
    assert_select "#board_lists [data-cover-color=green]"

    @board.update!(card_covers: false)
    get board_url(@board)
    assert_select "#board_lists [data-cover-color]", count: 0
  end

  test "saving the settings redraws every list for everyone viewing the board" do
    @board.lists.create!(name: "One", position: 1)
    @board.lists.create!(name: "Two", position: 2)

    assert_turbo_stream_broadcasts(@board, count: 2) do
      patch board_url(@board), params: { settings: "1", board: { show_complete_status: "0", card_covers: "1" } }
    end
    assert_redirected_to board_url(@board)
    @board.reload
    assert_not @board.show_complete_status
    assert @board.card_covers
  end

  # --- Trello's Leave board (2026-12-21) ---

  def shared_board_with_me
    owner = User.create!(email: "leave_owner@example.com", password: "password", name: "Owner")
    board = owner.boards.create!(name: "Their Board")
    board.board_users.create!(user: @user)
    card = board.lists.create!(name: "L", position: 1).cards.create!(title: "Shared card", position: 1)
    card.members << @user
    [board, card]
  end

  test "a member sees Leave board in the board menu; the owner doesn't" do
    board, = shared_board_with_me
    get board_url(board)
    assert_select "a[href=?][data-turbo-method=delete]", leave_board_path(board), text: /Leave board/

    get board_url(@board)
    assert_select "a[href=?]", leave_board_path(@board), count: 0
  end

  test "leaving takes you off the board and its cards, and lands on your boards" do
    board, card = shared_board_with_me

    delete leave_board_url(board)

    assert_redirected_to boards_path
    assert_not board.reload.members.include?(@user)
    assert_not card.reload.members.include?(@user)
  end

  test "the owner can't leave their own board, and a stranger's board is a 404" do
    delete leave_board_url(@board)
    assert_response :not_found
    assert @board.reload.user == @user

    stranger_board = User.create!(email: "leave_stranger@example.com", password: "password").boards.create!(name: "Nope")
    sign_in @user # the 404 page above doesn't carry the session on
    delete leave_board_url(stranger_board)
    assert_response :not_found
  end

  # --- the boards home page, held to Trello's (trello.com/u/<you>/boards, 2026-12-21) ---

  def home_section_headings
    css_select("main h2, h2").map { |h| h.text.squish }.uniq
  end

  test "home page sections run Starred boards, Recently viewed, then your boards, like Trello" do
    @user.board_favorites.create!(board: @board)
    get board_url(@board)

    get boards_url

    headings = home_section_headings
    starred, recent, mine = ["Starred boards", "Recently viewed", "Created by me"].map { |h| headings.index(h) }
    assert starred && recent && mine, "missing a section: #{headings.inspect}"
    assert_operator starred, :<, recent
    assert_operator recent, :<, mine
  end

  test "your boards are alphabetical, starred or not, with Create new board last" do
    zed = @user.boards.create!(name: "Zed Board")
    @user.boards.create!(name: "Alpha Board")
    @user.board_favorites.create!(board: zed)

    get boards_url

    section = css_select("[data-home-section=owned]").first
    tiles = section.css("[data-board-tile] h3").map { |h| h.text.strip }
    assert_equal ["Alpha Board", "Test Board", "Zed Board"], tiles
    last = section.css("[data-board-grid] > *").last
    assert_match "Create new board", last.text
  end

  test "home page tiles are Trello's: name only, and recently viewed uses the same tile, four at most" do
    5.times { |i| get board_url(@user.boards.create!(name: "Recent #{i}")) }

    get boards_url

    assert_no_match(/Updated .* ago/, response.body)
    recent = css_select("[data-home-section=recent]").first
    assert_equal 4, recent.css("[data-board-tile]").size
    assert recent.css("form.board-star-#{@user.boards.find_by!(name: "Recent 4").id}").any?, "recent tiles carry the star"
  end

  test "home page has no page-level New Board button, and always shows View all closed boards" do
    get boards_url

    assert_select "h1.sr-only", text: "Boards"
    assert_select "button", text: "New Board", count: 0
    assert_select "a[href=?]:not(.lg\\:hidden)", closed_boards_path, text: "View all closed boards"
  end

  test "visiting boards A, B, A yields recents in [A, B] order, most-recent first" do
    board_b = @user.boards.create!(name: "Board B")

    get board_url(@board)
    get board_url(board_b)
    get board_url(@board)

    get boards_url

    assert_response :success
    assert_equal [@board.id, board_b.id], session[:recent_board_ids]
  end

  test "recent boards cap holds at 6 — visiting a 7th drops the oldest" do
    boards = 6.times.map { |i| @user.boards.create!(name: "Extra #{i}") }
    boards.each { |b| get board_url(b) }
    get board_url(@board) # 7th distinct visit, @board pushes out boards.first

    get boards_url

    assert_response :success
    assert_equal 6, session[:recent_board_ids].size
    assert_not_includes session[:recent_board_ids], boards.first.id
    assert_equal @board.id, session[:recent_board_ids].first
  end

  test "a board the user loses access to disappears from recents without erroring" do
    other_owner = User.create!(email: "other_owner@example.com", password: "password")
    shared_board = other_owner.boards.create!(name: "Shared Board")
    shared_board.board_users.create!(user: @user)

    get board_url(shared_board)
    get board_url(@board)

    shared_board.board_users.find_by(user: @user).destroy

    get boards_url

    assert_response :success
    assert_equal [@board.id], session[:recent_board_ids]
  end

  test "board show renders each card with filter data attributes" do
    list = @board.lists.create!(name: "To Do") # new boards start with no lists
    card = list.cards.create!(title: "Filtered card", due_date: 2.days.from_now)
    label = @board.labels.first
    card.labels << label
    member = User.create!(email: "filter_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    card.members << member

    get board_url(@board)

    assert_response :success
    assert_match %r{data-filter-labels="#{label.id}"}, response.body
    assert_match %r{data-filter-members="#{member.id}"}, response.body
    assert_match %r{data-filter-due="upcoming"}, response.body
  end

  test "filter popover renders one checkbox per board label and board member" do
    member = User.create!(email: "filter_member2@example.com", password: "password")
    @board.board_users.create!(user: member)

    get board_url(@board)

    assert_response :success
    # +1 each for the "No labels" / "Unassigned" checkboxes.
    assert_equal @board.labels.count + 1, response.body.scan(/data-category="label"/).size
    assert_equal @board.active_members.count + 1, response.body.scan(/data-category="member"/).size
    assert_equal 5, response.body.scan(/data-category="due"/).size
  end

  # Trello deletes a board only once it's closed (Close board, then Delete).
  test "owner can destroy their board once it's closed" do
    @board.close!
    assert_difference('Board.count', -1) do
      delete board_url(@board)
    end
    assert_redirected_to root_url
  end

  test "an open board isn't deleted: close it first, like Trello" do
    assert_no_difference('Board.count') do
      delete board_url(@board)
    end
    assert_redirected_to board_url(@board)
    assert_equal "Close the board before deleting it.", flash[:alert]
  end

  test "the board menu offers Delete board only on a closed board" do
    get board_url(@board)
    assert_select "a[href=?][data-turbo-method=delete]", board_path(@board), count: 0

    @board.close!
    get board_url(@board)
    assert_select "a[href=?][data-turbo-method=delete]", board_path(@board), text: /Delete board/
  end

  test "the closed boards page offers Delete beside Reopen, to the owner only" do
    @board.close!
    get closed_boards_url
    assert_select "form[action=?] input[name=_method][value=delete]", board_path(@board)

    member = User.create!(email: "closed_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_in member
    get closed_boards_url
    assert_select "form[action=?]", board_path(@board), count: 0
  end

  test "a shared member cannot destroy the board" do
    member = User.create!(email: "member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    assert_no_difference('Board.count') do
      delete board_url(@board)
    end
    assert_response :not_found
  end

  test "a non-member cannot destroy another user's board" do
    outsider = User.create!(email: "outsider@example.com", password: "password")
    sign_out @user
    sign_in outsider

    assert_no_difference('Board.count') do
      delete board_url(@board)
    end
    assert_response :not_found
  end

  test "limited to admins, the edit page hides member controls from a member but still shows the list" do
    @board.update!(members_manage_people: false)
    member = User.create!(email: "member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    get edit_board_url(@board)

    assert_response :success
    assert_match member.email, response.body
    assert_no_match "Remove", response.body
    assert_no_match "Invite", response.body
  end

  test "edit page shows owner-only member controls to the owner" do
    member = User.create!(email: "member@example.com", password: "password")
    @board.board_users.create!(user: member)

    get edit_board_url(@board)

    assert_response :success
    assert_match "Remove", response.body
    assert_match "Invite", response.body
  end

  test "board render does not synchronously process card cover or board avatar variants" do
    list = @board.lists.create!(name: "To Do") # new boards start with no lists
    card = list.cards.create!(title: "Cover Card")
    card.attachments.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.png")),
      filename: "cover.png", content_type: "image/png"
    )
    @board.avatar.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.png")),
      filename: "avatar.png", content_type: "image/png"
    )
    @board.background.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.png")),
      filename: "background.png", content_type: "image/png"
    )

    # Neither variant has been processed yet (no background job ran in this
    # test), so if the view still called .processed inline, this would both
    # be slow and create ActiveStorage::VariantRecord rows here and now.
    assert_no_difference "ActiveStorage::VariantRecord.count" do
      get board_url(@board)
    end

    assert_response :success
    assert_match "/rails/active_storage/", response.body
  end

  test "updating a board with a background upload attaches it" do
    patch board_url(@board), params: {
      board: { background: fixture_file_upload("test.png", "image/png") }
    }

    assert_redirected_to board_url(@board)
    assert @board.reload.background.attached?
  end

  test "removing a board background purges it asynchronously" do
    @board.background.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.png")),
      filename: "background.png", content_type: "image/png"
    )

    assert_enqueued_with job: ActiveStorage::PurgeJob do
      patch board_url(@board), params: { board: { remove_background: "1" } }
    end

    assert_redirected_to board_url(@board)
  end

  test "boards index renders the photo tile for a board with only a background attached (no avatar)" do
    @board.background.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.png")),
      filename: "background.png", content_type: "image/png"
    )

    get boards_url

    assert_response :success
    # _cover.html.erb must branch on board_tile_url's presence, not on
    # board.avatar.attached? directly — else a background-only board (no
    # avatar) silently falls through to the gradient despite having a
    # valid tile URL.
    assert_match "/rails/active_storage/", response.body
  end

  test "switcher renders each board with its own cover gradient, not one shared hardcoded gradient" do
    other_board = @user.boards.create!(name: "Other Board")

    helper = Object.new.extend(BoardsHelper)
    gradient1 = helper.board_cover_gradient_classes(@board)
    gradient2 = helper.board_cover_gradient_classes(other_board)

    assert_not_equal gradient1, gradient2,
      "fixture boards must land in different gradient buckets for this test to prove anything"

    get switch_boards_url

    assert_response :success
    assert_match gradient1, response.body
    assert_match gradient2, response.body
  end

  test "board show query count stays flat as card count grows" do
    # Each size gets its own user + fresh sign-in — reusing one Warden
    # session across two `get`s in a row adds an extra session-revalidation
    # query on the second request that has nothing to do with card count,
    # which would make this test flaky/wrong.
    small = count_queries_for_board_show(cards_per_list: 5)
    large = count_queries_for_board_show(cards_per_list: 10)

    # Ceiling observed after the N+1 fixes (checklist_items eager-loaded
    # alongside checklists, comments read from the comments_count counter
    # cache instead of being loaded): a handful of includes queries plus
    # auth/session lookups. Small buffer over the observed number so an
    # unrelated future addition doesn't make this test flaky for no reason.
    # Bumped 13 -> 14 for the filter popover's board.labels read (a single
    # fixed-cost query, independent of card count — board.user/.members
    # were already loaded for the header avatar row and aren't duplicated).
    # Bumped 14 -> 19 for avatar support: board.user/.members avatar_attachment
    # + blob (preloaded via Preloader in BoardsController#show) plus the
    # BOARD_PAGE_INCLUDES member-chip avatar_attachment + blob preload. All
    # are fixed-cost — one lookup per distinct owner/member regardless of
    # how many cards or lists exist — which the equality assertion below
    # proves by holding flat at 5 vs 10 cards_per_list.
    # Bumped 19 -> 20 for board_background_url's board.background.attached?
    # check in the canvas wallpaper branch — a single fixed-cost lookup on
    # the board's own attachment, once per page load, independent of cards.
    # Bumped 20 -> 21 for the top-nav notifications bell's unread-count
    # query (current_user.notifications.unread.count) — renders on every
    # page, fixed-cost, independent of card count.
    # Bumped 21 -> 22 for boards/_watched_cards' single pluck of the current
    # user's watched card ids on this board. ONE query for the whole page, not
    # one per card — the tile badges read that one set client-side rather than
    # each asking the DB (which is also why cards/_card can stay free of
    # current_user). The helper below watches a card in every list, so a
    # per-card or per-list lookup would show up as growth in the equality
    # assertion rather than hiding under this ceiling.
    # Bumped 22 -> 23 for the board-title menu's new watch toggle
    # (board.watched_by?(current_user) in boards/_watch_menu_item) — one
    # fixed-cost lookup on the current user's own board_watchers row, once per
    # page load, independent of card count.
    # Bumped 23 -> 25 for the top-nav search dropdown's Recent boards, which
    # like Trello's are the recently viewed boards drawn with their own covers:
    # ApplicationController#recently_viewed_boards preloads both cover
    # attachments, two fixed-cost queries however many boards are listed (four
    # at most) and independent of card count.
    assert_operator small, :<=, 25

    assert_equal small, large, "query count must not grow with card count (N+1 regression)"
  end

  # --- failure branches must not 500 on a turbo-stream-only request ---
  #
  # boards/new and boards/edit exist only as HTML, and `render :new/:edit` looks
  # the template up in the REQUEST's formats — so a turbo-stream-only Accept found
  # nothing and raised MissingTemplate. These are plain full-page forms whose
  # success path is a redirect, so the fix pins the render to HTML and keeps 422
  # (Turbo needs a 4xx to re-render a form).
  TURBO_STREAM_ONLY = { "Accept" => "text/vnd.turbo-stream.html" }.freeze

  test "create with a blank name does not raise for a turbo-stream-only request" do
    assert_no_difference "Board.count" do
      post boards_url, params: { board: { name: "" } }, headers: TURBO_STREAM_ONLY
    end

    assert_response :unprocessable_entity
    assert_match(/can&#39;t be blank/, response.body,
                 "the failure must be conveyed as readable text, not just a wrapper class")
  end

  test "create with a blank name re-renders the form with 422 for an HTML request" do
    assert_no_difference "Board.count" do
      post boards_url, params: { board: { name: "" } }, headers: { "Accept" => "text/html" }
    end

    assert_response :unprocessable_entity
    assert_select "form"
    assert_select "p.text-danger-fg", text: "can't be blank"
  end

  test "update with a blank name does not raise for a turbo-stream-only request" do
    original = @board.name

    patch board_url(@board), params: { board: { name: "" } }, headers: TURBO_STREAM_ONLY

    assert_response :unprocessable_entity
    assert_equal original, @board.reload.name
  end

  test "update with a blank name re-renders the form with 422 for an HTML request" do
    patch board_url(@board), params: { board: { name: "" } }, headers: { "Accept" => "text/html" }

    assert_response :unprocessable_entity
    assert_select "form"
    assert_select "p.text-danger-fg", text: "can't be blank"
  end

  # --- validation messages on the board forms ---
  #
  # Both forms previously conveyed a failed save ONLY through Rails'
  # field_with_errors wrapper, which this app has no CSS for at all — so a blank
  # name produced no visible feedback whatsoever. These assert the message text,
  # deliberately: asserting the wrapper class is what let the gap hide.

  test "create with a blank name shows the error message next to the name field" do
    post boards_url, params: { board: { name: "" } }

    assert_response :unprocessable_entity
    assert_select "p.text-danger-fg", text: "can't be blank"
    # The field itself is flagged too, mirroring account/profile.
    assert_select "input#board_name.border-danger-600"
  end

  test "update with a blank name shows the error message next to the name field" do
    patch board_url(@board), params: { board: { name: "" } }

    assert_response :unprocessable_entity
    assert_select "p.text-danger-fg", text: "can't be blank"
    assert_select "input#board_name.border-danger-600"
  end

  test "a successful board create renders no error message" do
    post boards_url, params: { board: { name: "Valid Board Name" } }

    assert_redirected_to board_url(Board.find_by!(name: "Valid Board Name"))
  end

  # --- invite addresses on create ---
  #
  # The New board form's invite list goes through the same Share as the
  # board's Share dialog (Board#share_with): an address with an account is
  # added, and one with no account is invited by email (as in Trello), not
  # reported as "not found". The notice names who was invited.

  test "board create with a mix of accounts and new addresses adds the accounts and invites the rest" do
    invitee = User.create!(email: "real@example.com", password: "password")

    assert_emails 1 do
      post boards_url, params: { board: { name: "Mixed Invites" }, emails: "#{invitee.email}, ghost@example.com" }
    end

    board = Board.find_by!(name: "Mixed Invites")
    assert_redirected_to board_url(board)
    assert_includes board.board_users.map(&:user), invitee
    assert_equal ["ghost@example.com"], board.invitations.pluck(:email)
    follow_redirect!
    assert_match "Invite sent to ghost@example.com.", flash[:notice]
    assert_no_match "real@example.com", flash[:notice]
  end

  test "board create with only new addresses invites all of them, and names anything that isn't an address" do
    post boards_url, params: { board: { name: "All New" }, emails: "ghost1@example.com, ghost2@example.com, nope" }

    board = Board.find_by!(name: "All New")
    assert_equal %w[ghost1@example.com ghost2@example.com], board.invitations.order(:email).pluck(:email)
    follow_redirect!
    assert_match "Invites sent to ghost1@example.com, ghost2@example.com.", flash[:notice]
    assert_match "Not an email address: nope.", flash[:notice]
  end

  test "board create with all matched emails shows no unmatched warning" do
    invitee = User.create!(email: "real2@example.com", password: "password")

    post boards_url, params: { board: { name: "All Matched" }, emails: invitee.email }

    board = Board.find_by!(name: "All Matched")
    assert_redirected_to board_url(board)
    follow_redirect!
    assert_equal "Board created successfully!", flash[:notice]
  end

  test "the board form shows no error message before submission" do
    get new_board_url

    assert_response :success
    assert_select "p.text-danger-fg", false, "a pristine form must not show errors"
  end

  # --- board activity feed ---

  test "activity feed lists activities for cards on this board" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Feed Card")
    Activity.create!(user: @user, card: card, action: "created")

    get activity_board_url(@board)

    assert_response :success
    assert_match "Feed Card", response.body
    assert_match "created this card", response.body
  end

  test "activity feed excludes activities from another board" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    mine = list.cards.create!(title: "Mine Card")
    Activity.create!(user: @user, card: mine, action: "created")

    other_board = @user.boards.create!(name: "Other Board")
    other_list = other_board.lists.create!(name: "Other List", position: 1)
    other_card = other_list.cards.create!(title: "Elsewhere Card")
    Activity.create!(user: @user, card: other_card, action: "created")

    get activity_board_url(@board)

    assert_response :success
    assert_match "Mine Card", response.body
    assert_no_match(/Elsewhere Card/, response.body)
  end

  test "activity feed orders newest first" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    older_card = list.cards.create!(title: "Older Card")
    newer_card = list.cards.create!(title: "Newer Card")
    Activity.create!(user: @user, card: older_card, action: "created", created_at: 2.days.ago)
    Activity.create!(user: @user, card: newer_card, action: "created", created_at: 1.hour.ago)

    get activity_board_url(@board)

    assert_response :success
    assert_operator response.body.index("Newer Card"), :<, response.body.index("Older Card")
  end

  test "activity feed caps at 50 entries" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Feed Card")
    55.times { |i| Activity.create!(user: @user, card: card, action: "renamed", description: "Rename #{i}") }

    get activity_board_url(@board)

    assert_response :success
    assert_equal 50, response.body.scan(/data-activity-row/).size
  end

  test "activity feed shows an empty state when the board has no activity" do
    get activity_board_url(@board)

    assert_response :success
    assert_match "No activity yet.", response.body
  end

  test "activity feed on a board the user has no access to is not found" do
    stranger = User.create!(email: "feed_stranger@example.com", password: "password")
    other_board = stranger.boards.create!(name: "Private Board")

    get activity_board_url(other_board)

    assert_response :not_found
  end

  test "activity feed redirects unauthenticated users" do
    sign_out @user

    get activity_board_url(@board)

    assert_redirected_to new_user_session_url
  end

  test "activity feed query count stays flat as activity count grows" do
    small = count_queries_for_board_activity(activity_count: 5)
    large = count_queries_for_board_activity(activity_count: 10)

    assert_equal small, large, "query count must not grow with activity count (N+1 regression)"
  end

  # --- comments merged into the board activity feed ---

  test "activity feed includes a comment on a card on this board" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Commented Card")
    card.comments.create!(user: @user, content: "A comment worth seeing")

    get activity_board_url(@board)

    assert_response :success
    assert_match "A comment worth seeing", response.body
    assert_match "Commented Card", response.body
    assert_match "commented on", response.body
  end

  # Review finding: Board#lists leaves archived lists out, so scoping these
  # two pages through it hid an archived card whose list was later archived
  # (it couldn't be seen, restored or deleted) and dropped its history.
  test "Archived items still lists an archived card whose list is archived too" do
    list = @board.lists.create!(name: "Shelved", position: 1)
    card = list.cards.create!(title: "Archived before its list")
    card.update!(archived_at: Time.current)
    list.archive!

    get archive_board_url(@board)

    assert_response :success
    assert_match "Archived before its list", response.body
  end

  test "board activity keeps the history of cards in an archived list" do
    list = @board.lists.create!(name: "Shelved", position: 1)
    card = list.cards.create!(title: "Old work")
    Activity.create!(user: @user, card: card, action: "created")
    list.archive!

    get activity_board_url(@board)

    assert_match "Old work", response.body
  end

  # Trello's board activity switch: All / Comments.
  test "activity feed with filter=comments shows only comments, and Load more keeps it" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Commented Card")
    Activity.create!(user: @user, card: card, action: "created")
    card.comments.create!(user: @user, content: "A comment worth seeing")

    get activity_board_url(@board, filter: "comments")

    assert_response :success
    assert_match "A comment worth seeing", response.body
    assert_no_match "created this card", response.body
    assert_select "a[aria-current=page]", text: "Comments"
  end

  test "Load more on the comments view asks for more comments" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Chatty")
    51.times { |i| card.comments.create!(user: @user, content: "c#{i}") }

    get activity_board_url(@board, filter: "comments")

    assert_select "a#activity_load_more[href*='filter=comments']"
  end

  test "activity feed excludes a comment on another board's card" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    list.cards.create!(title: "Mine Card").comments.create!(user: @user, content: "Local comment body")

    other_board = @user.boards.create!(name: "Other Board")
    other_list = other_board.lists.create!(name: "Other List", position: 1)
    other_list.cards.create!(title: "Elsewhere Card").comments.create!(user: @user, content: "Foreign comment body")

    get activity_board_url(@board)

    assert_response :success
    assert_match "Local comment body", response.body
    assert_no_match(/Foreign comment body/, response.body)
  end

  test "activity feed interleaves comments and activities strictly newest-first" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Interleaved Card")

    Activity.create!(user: @user, card: card, action: "renamed", description: "OLDEST-ACTIVITY", created_at: 4.hours.ago)
    card.comments.create!(user: @user, content: "MIDDLE-COMMENT", created_at: 3.hours.ago)
    Activity.create!(user: @user, card: card, action: "renamed", description: "NEWER-ACTIVITY", created_at: 2.hours.ago)
    card.comments.create!(user: @user, content: "NEWEST-COMMENT", created_at: 1.hour.ago)

    get activity_board_url(@board)

    assert_response :success
    positions = %w[NEWEST-COMMENT NEWER-ACTIVITY MIDDLE-COMMENT OLDEST-ACTIVITY].map { |m| response.body.index(m) }
    assert_equal positions.compact, positions, "every marker should be present"
    assert_equal positions.sort, positions, "feed must be strictly newest-first across both types"
  end

  test "activity feed caps the merged result at 50 rows, newest first" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Busy Card")

    # 40 of each: the merged newest-50 must be drawn from both sides, which is
    # why each side is fetched 50-deep before merging.
    40.times { |i| Activity.create!(user: @user, card: card, action: "renamed", description: "A#{i}", created_at: (100 - i).minutes.ago) }
    40.times { |i| card.comments.create!(user: @user, content: "C#{i}", created_at: (60 - i).minutes.ago) }

    get activity_board_url(@board)

    assert_response :success
    assert_equal 50, response.body.scan(/data-feed-row/).size

    # The newest 50 of those 80 are: all 40 comments (newest) + the 10 newest
    # activities. So the oldest activities must have fallen off the end.
    assert_match "C39", response.body
    assert_no_match(/\bA0\b/, response.body)
  end

  test "activity feed truncates a long comment body" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Long Comment Card")
    body = "L" * 300
    card.comments.create!(user: @user, content: body)

    get activity_board_url(@board)

    assert_response :success
    assert_no_match(/L{200}/, response.body, "the full 300-char body must not be rendered")
    assert_match(/L{100}/, response.body, "a healthy prefix of the body should still show")
  end

  test "activity feed escapes HTML in a comment body rather than rendering it" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "XSS Card")
    card.comments.create!(user: @user, content: "<script>alert('x')</script><b>bold</b>")

    get activity_board_url(@board)

    assert_response :success
    assert_no_match(%r{<script>alert}, response.body)
    assert_no_match(%r{<b>bold</b>}, response.body)
    assert_match "&lt;script&gt;", response.body
    assert_match "&lt;b&gt;bold&lt;/b&gt;", response.body
  end

  # Regression: an ERB output tag written inside a `<%#` comment in one of the
  # feed partials terminated the comment at its own "%>" and leaked the rest of
  # the comment text onto the page as visible content. Caught in the browser,
  # not by the content assertions above — hence this guard.
  test "activity feed renders no leaked ERB source text" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Leak Check Card")
    Activity.create!(user: @user, card: card, action: "created")
    card.comments.create!(user: @user, content: "Leak check comment")

    get activity_board_url(@board)

    assert_response :success
    feed = response.body[/<h1.*?<\/div>\s*<\/div>\s*<\/div>/m] || response.body
    assert_no_match(/%>/, feed, "raw ERB fragment leaked into the rendered feed")
    assert_no_match(/\blocals:/, feed, "partial documentation leaked into the rendered feed")
  end

  test "activity feed query count stays flat as comment count grows" do
    small = count_queries_for_board_activity(activity_count: 5, comment_count: 5)
    large = count_queries_for_board_activity(activity_count: 5, comment_count: 10)

    assert_equal small, large, "query count must not grow with comment count (N+1 regression)"
  end

  # --- board activity pagination ---
  #
  # Offset/page-based, deliberately NOT a created_at cursor: archive_all_cards
  # writes one Activity per card within the same second, so timestamp ties are
  # routine rather than theoretical, and a `created_at <` cursor would skip or
  # repeat tied rows. A composite (created_at, id) cursor can't work either,
  # because the feed merges two tables with independent id spaces.
  #
  # The risk offset paging carries instead is a non-deterministic sort: if two
  # requests order tied rows differently, page 2 repeats or skips. Hence the
  # tie test below, and the total ordering the controller sorts by.

  test "activity feed page 2 returns the next rows with no overlap and no gaps" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Paged Card")

    # 120 rows alternating type, every one a distinct timestamp so the expected
    # order is unambiguous. Ties get their own test below.
    120.times do |i|
      if i.even?
        Activity.create!(user: @user, card: card, action: "renamed",
                         description: "PA#{i}", created_at: (500 - i).minutes.ago)
      else
        card.comments.create!(user: @user, content: "PC#{i}", created_at: (500 - i).minutes.ago)
      end
    end

    get activity_board_url(@board)
    assert_response :success
    page1 = feed_row_ids
    assert_equal 50, page1.size, "page 1 should be a full page"

    get activity_board_url(@board, page: 2)
    assert_response :success
    page2 = feed_row_ids
    assert_equal 50, page2.size, "page 2 should be a full page"

    assert_empty page1 & page2, "page 2 must not repeat any row from page 1"
    assert_equal 100, (page1 + page2).uniq.size
    # No gaps: the two pages together must be exactly the newest 100 rows, in order.
    assert_equal expected_feed_ids(@board).first(100), page1 + page2
  end

  test "activity feed ordering holds across the page boundary" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Boundary Card")

    120.times do |i|
      if i.even?
        Activity.create!(user: @user, card: card, action: "renamed",
                         description: "BA#{i}", created_at: (500 - i).minutes.ago)
      else
        card.comments.create!(user: @user, content: "BC#{i}", created_at: (500 - i).minutes.ago)
      end
    end

    get activity_board_url(@board)
    last_of_page1 = resolve_feed_row(feed_row_ids.last)

    get activity_board_url(@board, page: 2)
    first_of_page2 = resolve_feed_row(feed_row_ids.first)

    assert_operator last_of_page1.created_at, :>, first_of_page2.created_at,
                    "the last row of page 1 must be newer than the first row of page 2"
  end

  test "activity feed page with tied created_at neither repeats nor skips a row" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Tied Card")

    # The archive_all_cards shape: a burst of rows sharing one timestamp, with
    # the 50-row page boundary landing INSIDE the tied group.
    tied_at = 2.hours.ago.change(usec: 0)
    40.times { |i| Activity.create!(user: @user, card: card, action: "archived", description: "TA#{i}", created_at: tied_at) }
    30.times { |i| card.comments.create!(user: @user, content: "TC#{i}", created_at: tied_at) }

    get activity_board_url(@board)
    page1 = feed_row_ids
    assert_equal 50, page1.size

    get activity_board_url(@board, page: 2)
    page2 = feed_row_ids
    assert_equal 20, page2.size, "the remaining tied rows should all come back"

    assert_empty page1 & page2, "tied rows must not repeat across pages"
    assert_equal 70, (page1 + page2).uniq.size, "every tied row must appear exactly once"
  end

  test "activity feed shows Load more on a full page and hides it on a short final page" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Short Page Card")

    60.times { |i| Activity.create!(user: @user, card: card, action: "renamed", description: "SA#{i}", created_at: (200 - i).minutes.ago) }

    get activity_board_url(@board)
    assert_response :success
    assert_equal 50, feed_row_ids.size
    assert_match(/id="activity_load_more"/, response.body, "a full page should offer Load more")

    get activity_board_url(@board, page: 2)
    assert_response :success
    assert_equal 10, feed_row_ids.size
    assert_no_match(/id="activity_load_more"/, response.body, "a short final page has no more history")
  end

  test "activity feed hides Load more when the whole feed fits on one page" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Tiny Feed Card")
    Activity.create!(user: @user, card: card, action: "renamed", description: "ONLY-ONE")

    get activity_board_url(@board)

    assert_response :success
    assert_no_match(/id="activity_load_more"/, response.body)
  end

  test "activity feed treats a junk or out-of-range page param as page 1" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Junk Page Card")
    60.times { |i| Activity.create!(user: @user, card: card, action: "renamed", description: "JA#{i}", created_at: (200 - i).minutes.ago) }

    get activity_board_url(@board)
    page1 = feed_row_ids

    ["0", "-3", "abc", ""].each do |junk|
      get activity_board_url(@board, page: junk)
      assert_response :success
      assert_equal page1, feed_row_ids, "page=#{junk.inspect} should fall back to page 1"
    end
  end

  test "activity feed page 2 appends into the feed via turbo_stream" do
    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Append Card")
    60.times { |i| Activity.create!(user: @user, card: card, action: "renamed", description: "NA#{i}", created_at: (200 - i).minutes.ago) }

    get activity_board_url(@board, page: 2), as: :turbo_stream

    assert_response :success
    # Appends the rows into the existing container rather than replacing the feed.
    assert_match(/<turbo-stream action="append" target="activity_feed_rows"/, response.body)
    # And updates the Load more control itself — this is the short final page,
    # so the control must be emptied out.
    assert_match(/<turbo-stream action="replace" target="activity_load_more_frame"/, response.body)
    assert_no_match(/id="activity_load_more"/, response.body)
  end

  test "activity pagination does not leak another board's rows" do
    other_board = boards(:two)
    other_list = other_board.lists.create!(name: "Other List", position: 1)
    other_card = other_list.cards.create!(title: "Other Card")
    60.times { |i| Activity.create!(user: users(:two), card: other_card, action: "renamed", description: "FOREIGN#{i}", created_at: (200 - i).minutes.ago) }

    list = @board.lists.create!(name: "Feed List", position: 1)
    card = list.cards.create!(title: "Mine Card")
    60.times { |i| Activity.create!(user: @user, card: card, action: "renamed", description: "MINE#{i}", created_at: (200 - i).minutes.ago) }

    get activity_board_url(@board, page: 2)

    assert_response :success
    assert_no_match(/FOREIGN/, response.body)
  end

  private

  # Row identities as rendered, in document order — "activity_12" / "comment_7".
  # Identity has to carry the type: the feed merges two tables with independent
  # id spaces, so a bare id would collide across them.
  def feed_row_ids
    response.body.scan(/data-feed-row="([^"]+)"/).flatten
  end

  def resolve_feed_row(dom_id)
    type, id = dom_id.split("_")
    type == "activity" ? Activity.find(id) : Comment.find(id)
  end

  # The whole feed for a board, newest first, as row identities. Only meaningful
  # when every row has a distinct created_at — with ties the true order is not
  # determined by timestamp alone, which is the point of the tie test.
  def expected_feed_ids(board)
    card_ids = Card.where(list_id: board.lists.select(:id)).select(:id)
    rows = Activity.where(card_id: card_ids).to_a + Comment.where(card_id: card_ids).to_a
    rows.sort_by(&:created_at).reverse.map { |r| ActionView::RecordIdentifier.dom_id(r) }
  end

  def count_queries_for_board_activity(activity_count:, comment_count: 0)
    # Keyed on BOTH counts — the comment-growth test calls this twice with the
    # same activity_count, and a shared email would collide on uniqueness.
    suffix = "#{activity_count}x#{comment_count}"
    user = User.create!(email: "feedperf#{suffix}@example.com", password: "password")
    attach_test_avatar(user)
    sign_in user

    board = user.boards.create!(name: "Feed Perf Board #{suffix}")
    board.lists.destroy_all
    list = board.lists.create!(name: "List", position: 1)

    # A second actor with their own avatar, so the feed renders more than one
    # distinct user's avatar — proving the per-user avatar preload is fixed
    # cost (one lookup per distinct actor) rather than per activity row.
    other = User.create!(email: "feedperfother#{suffix}@example.com", password: "password")
    attach_test_avatar(other)
    board.board_users.create!(user: other)

    # One card per activity, so a missing `card: :list` include shows up as
    # growth too, not just a missing `:user` include.
    activity_count.times do |i|
      card = list.cards.create!(title: "Card #{i}")
      Activity.create!(user: i.even? ? user : other, card: card, action: "created")
    end

    # One card per comment too, so a missing `card: :list` on the comment side
    # shows up as growth rather than being masked by an already-loaded card.
    comment_count.times do |i|
      card = list.cards.create!(title: "Commented Card #{i}")
      card.comments.create!(user: i.even? ? user : other, content: "Comment #{i}")
    end

    result = count_queries { get activity_board_url(board) }
    assert_response :success
    sign_out user
    result
  end

  def count_queries_for_board_show(cards_per_list:)
    user = User.create!(email: "perf#{cards_per_list}@example.com", password: "password")
    attach_test_avatar(user)
    sign_in user

    board = user.boards.create!(name: "Perf Board #{cards_per_list}")
    board.lists.destroy_all # drop the seeded defaults for a controlled count

    # A second, avatar-attached member — exercises the board header's
    # member-strip avatar AND the BOARD_PAGE_INCLUDES member-chip avatar
    # path, not just the (already-loaded) board owner.
    member = User.create!(email: "perfmember#{cards_per_list}@example.com", password: "password")
    attach_test_avatar(member)
    board.board_users.create!(user: member)

    first_card = nil
    3.times do |i|
      list = board.lists.create!(name: "List #{i}", position: i + 1)
      cards_per_list.times do |j|
        card = list.cards.create!(title: "Card #{i}-#{j}")
        first_card ||= card
        # One watched card per list, and a watched card whose index scales with
        # cards_per_list, so the watched-ids lookup is exercised at both sizes.
        # If it were ever done per card (or per list) instead of as one pluck,
        # this is what would make the count grow.
        CardWatcher.create!(card: card, user: user) if j.zero? || j == cards_per_list - 1
        2.times do |k|
          checklist = card.checklists.create!(title: "Checklist #{k}", position: k + 1)
          3.times { |m| checklist.checklist_items.create!(content: "Item #{m}", position: m + 1) }
        end
        2.times { |c| card.comments.create!(content: "Comment #{c}", user: user) }
      end
    end
    # Fixed at one card regardless of cards_per_list — this proves the
    # member-chip avatar preload doesn't scale with card count either.
    CardMember.create!(card: first_card, user: member)

    result = count_queries { get board_url(board) }
    assert_response :success
    sign_out user
    result
  end

  def attach_test_avatar(user)
    user.avatar.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test.png")),
      filename: "avatar.png", content_type: "image/png"
    )
  end

  # ============================================================
  # Close / reopen a board
  #
  # Closing hides a board from every listing and cross-board aggregation but
  # leaves it intact and reachable by direct URL so its owner can reopen it.
  # The filtering deliberately does NOT live in User#all_boards/#all_lists/
  # #all_cards (those back authorization — scoping them would 404 the very page
  # that offers Reopen), so each listing site carries the filter itself. That
  # makes "a call site was missed" the realistic failure mode, which is why
  # there's one absence test per aggregation below rather than one general one.
  # ============================================================

  test "closing sets closed_at and reopening clears it" do
    assert_nil @board.closed_at

    patch close_board_url(@board)
    assert_redirected_to boards_url
    assert_not_nil @board.reload.closed_at
    assert @board.closed?

    patch reopen_board_url(@board)
    assert_redirected_to board_url(@board)
    assert_nil @board.reload.closed_at
    assert_not @board.closed?
  end

  test "a shared member cannot close the board" do
    member = User.create!(email: "close_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    patch close_board_url(@board)

    assert_response :not_found
    assert_nil @board.reload.closed_at, "closed_at must be unchanged"
  end

  test "a shared member cannot reopen the board" do
    member = User.create!(email: "reopen_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    @board.close!
    closed_at = @board.closed_at
    sign_out @user
    sign_in member

    patch reopen_board_url(@board)

    assert_response :not_found
    assert_equal closed_at.to_i, @board.reload.closed_at.to_i, "closed_at must be unchanged"
  end

  test "a non-member cannot close another user's board" do
    outsider = User.create!(email: "close_outsider@example.com", password: "password")
    sign_out @user
    sign_in outsider

    patch close_board_url(@board)

    assert_response :not_found
    assert_nil @board.reload.closed_at
  end

  # --- absence from board listings ---

  test "a closed board is absent from the boards index owned section" do
    get boards_url
    assert_select "a[href=?]", board_path(@board), minimum: 1

    @board.close!
    get boards_url

    assert_response :success
    assert_select "a[href=?]", board_path(@board), count: 0
  end

  test "a closed board shared with the user is absent from the index shared section" do
    owner = User.create!(email: "shared_owner@example.com", password: "password")
    shared = owner.boards.create!(name: "Shared Board")
    shared.board_users.create!(user: @user)

    get boards_url
    assert_select "a[href=?]", board_path(shared), minimum: 1

    shared.close!
    get boards_url

    assert_response :success
    assert_select "a[href=?]", board_path(shared), count: 0
  end

  # Favouriting is independent of closing, so a starred board that gets closed
  # is the case most likely to slip through — it's read from favorited_boards,
  # a different scope than the owned/shared sections.
  test "a favourited closed board is absent from the starred section and sidebar" do
    current_user_favorite = @user.board_favorites.create!(board: @board)
    assert current_user_favorite.persisted?

    get boards_url
    assert_select "#starred_section a[href=?]", board_path(@board), minimum: 1

    @board.close!
    get boards_url

    assert_response :success
    assert_select "#starred_section a[href=?]", board_path(@board), count: 0
    assert_select "a[href=?]", board_path(@board), count: 0,
                  message: "a closed board must not appear anywhere on the index"
  end

  test "toggling a favourite does not resurrect a closed board into the starred section" do
    @user.board_favorites.create!(board: @board)
    @board.close!
    other = @user.boards.create!(name: "Still Open")

    patch toggle_favorite_board_url(other), as: :turbo_stream

    assert_response :success
    assert_no_match(/#{board_path(@board)}"/, response.body,
                    "the re-rendered starred section must still exclude the closed board")
  end

  test "a closed board is absent from the switcher" do
    get switch_boards_url
    assert_select "a[href=?]", board_path(@board), minimum: 1

    @board.close!
    get switch_boards_url

    assert_response :success
    assert_select "a[href=?]", board_path(@board), count: 0
  end

  test "a closed board is absent from recently viewed" do
    get board_url(@board) # seeds session[:recent_board_ids]
    get boards_url
    assert_select "a[href=?]", board_path(@board), minimum: 1

    @board.close!
    get boards_url

    assert_response :success
    assert_select "a[href=?]", board_path(@board), count: 0
  end

  test "boards#closed lists the closed board and not the open one" do
    open_board = @user.boards.create!(name: "Open Board")
    @board.close!

    get closed_boards_url

    assert_response :success
    # Scoped to the list — the top nav's switch-boards popover legitimately
    # links every OPEN board on every page, this one included.
    assert_select "#closed_boards_list a[href=?]", board_path(@board), minimum: 1
    assert_select "#closed_boards_list a[href=?]", board_path(open_board), count: 0
    assert_select "form[action=?]", reopen_board_path(@board), count: 1
  end

  test "boards#closed renders the empty-state placeholder when nothing is closed" do
    get closed_boards_url

    assert_response :success
    assert_select ".fa-box-archive"
    assert_select "p", text: "No closed boards."
  end

  test "boards#closed shows a shared closed board but no Reopen control for a non-owner" do
    owner = User.create!(email: "closed_owner@example.com", password: "password")
    shared = owner.boards.create!(name: "Shared Closed")
    shared.board_users.create!(user: @user)
    shared.close!

    get closed_boards_url

    assert_response :success
    assert_select "a[href=?]", board_path(shared), minimum: 1
    assert_select "form[action=?]", reopen_board_path(shared), count: 0,
                  message: "reopen is for admins, matching set_admin_board"
  end

  test "reopening restores the board to the index" do
    @board.close!
    get boards_url
    assert_select "a[href=?]", board_path(@board), count: 0

    patch reopen_board_url(@board)
    get boards_url

    assert_response :success
    assert_select "a[href=?]", board_path(@board), minimum: 1
  end

  # --- the board itself still resolves, and shows the banner ---

  test "the owner can still open a closed board by direct URL and sees the banner and Reopen" do
    list = @board.lists.create!(name: "Todo", position: 1)
    card = list.cards.create!(title: "Still here", position: 1)
    @board.close!

    get board_url(@board)

    assert_response :success
    assert_select "[role=status]", text: /This board is closed/
    assert_select "form[action=?]", reopen_board_path(@board), count: 1
    # Non-destructive: the board still renders its lists and cards.
    assert_select "##{ActionView::RecordIdentifier.dom_id(card)}", count: 1
    assert_match(/Todo/, response.body)
  end

  test "a shared member can open a closed board but sees no Reopen control" do
    member = User.create!(email: "banner_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    @board.close!
    sign_out @user
    sign_in member

    get board_url(@board)

    assert_response :success
    assert_select "[role=status]", text: /This board is closed/
    assert_select "form[action=?]", reopen_board_path(@board), count: 0
  end

  test "an open board renders no closed banner and the menu offers Close board" do
    get board_url(@board)

    assert_response :success
    assert_select "#main-content [role=status]", count: 0
    assert_select "a[href=?]", close_board_path(@board), count: 1
  end

  test "a closed board's menu does not offer Close board again" do
    @board.close!

    get board_url(@board)

    assert_response :success
    assert_select "a[href=?]", close_board_path(@board), count: 0
  end

  test "a shared member's board menu offers no Close board" do
    member = User.create!(email: "menu_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    get board_url(@board)

    assert_response :success
    assert_select "a[href=?]", close_board_path(@board), count: 0
  end

  # --- deleting a closed board ---


  test "a closed board can still be destroyed by its owner" do
    @board.close!

    assert_difference "Board.count", -1 do
      delete board_url(@board)
    end
    assert_redirected_to root_url
  end

  # --- authorization scopes stay unscoped ---

  test "all_boards, all_lists and all_cards still resolve a closed board" do
    list = @board.lists.create!(name: "Todo", position: 1)
    card = list.cards.create!(title: "Reachable", position: 1)
    @board.close!

    assert_includes @user.all_boards, @board,
                    "all_boards backs authorization and must not filter closed boards"
    assert_includes @user.all_lists, list
    assert_includes @user.all_cards, card

    # ...and the open_* listing counterparts do filter.
    assert_not_includes @user.open_boards, @board
    assert_not_includes @user.open_lists, list
    assert_not_includes @user.open_cards, card
  end

  test "the board show query count still holds with the closed banner rendered" do
    @board.close!
    count = count_queries { get board_url(@board) }
    assert_response :success
    assert_operator count, :<=, 21
  end

  # --- #copy (board-title menu) ---
  #
  # The hard part is LABEL REMAPPING: labels belong_to :board, so Card#copy_to's
  # default `copy.label_ids = label_ids` would attach the SOURCE board's label rows
  # to cards on the copy. Board#copy_to creates new Label rows first and translates
  # through a {source_label_id => new_label_id} map.

  # A board with real content: two lists in order, a fully-associated card, an
  # archived card, a member, a favourite, an avatar and a background.
  def rich_board
    board = @user.boards.create!(name: "Rich Board")
    board.lists.destroy_all # drop the seeded defaults for a controlled shape

    member = User.create!(email: "copy-member@example.com", password: "password")
    board.board_users.create!(user: member)
    @user.board_favorites.create!(board: board)

    first  = board.lists.create!(name: "First",  position: 1, card_limit: 3)
    second = board.lists.create!(name: "Second", position: 2)

    card = first.cards.create!(title: "Labelled card", description: "Body")
    card.labels << board.labels.first << board.labels.second
    card.members << member
    cl = card.checklists.create!(title: "Steps", position: 1)
    cl.checklist_items.create!(content: "Item", completed: true, position: 1)
    card.attachments.attach(io: File.open(Rails.root.join("test/fixtures/files/test.png")),
                            filename: "test.png", content_type: "image/png")
    CardWatcher.create!(card: card, user: @user)

    archived = first.cards.create!(title: "Archived card")
    archived.archive!
    second.cards.create!(title: "Plain card")

    board.avatar.attach(io: File.open(Rails.root.join("test/fixtures/files/test.png")),
                        filename: "avatar.png", content_type: "image/png")
    board.background.attach(io: File.open(Rails.root.join("test/fixtures/files/test.png")),
                            filename: "bg.png", content_type: "image/png")

    [board, card, archived, member]
  end

  test "copy duplicates lists in position order with their active cards" do
    board, = rich_board

    assert_difference -> { Board.count }, 1 do
      post copy_board_url(board), params: { name: "The Copy" }
    end

    copy = Board.find_by!(name: "The Copy")
    assert_redirected_to board_url(copy)

    assert_equal ["First", "Second"], copy.lists.order(:position).map(&:name)
    assert_equal 3, copy.lists.order(:position).first.card_limit
    assert_equal ["Labelled card"], copy.lists.order(:position).first.cards.map(&:title)
    assert_equal ["Plain card"], copy.lists.order(:position).second.cards.map(&:title)
  end

  test "copy defaults the name to Copy of the source" do
    board, = rich_board

    post copy_board_url(board)

    assert Board.exists?(name: "Copy of Rich Board")
  end

  # THE test that matters.
  test "labels are NEW rows on the new board, and copied cards reference those" do
    board, source_card, = rich_board

    post copy_board_url(board), params: { name: "Label Copy" }

    copy = Board.find_by!(name: "Label Copy")
    copied_card = copy.lists.order(:position).first.cards.first

    assert_equal source_card.labels.count, copied_card.labels.count
    assert_equal 2, copied_card.labels.count

    # New rows: different ids, all belonging to the COPY.
    assert_empty copied_card.label_ids & source_card.label_ids,
                 "a copied card must not reference the source board's label rows"
    copied_card.labels.each do |label|
      assert_equal copy.id, label.board_id, "every label on the copy belongs to the copy"
    end

    # Same content, so the card looks identical to the user.
    assert_equal source_card.labels.map(&:color).sort, copied_card.labels.map(&:color).sort
  end

  test "the copy gets its own full label palette, not the source's rows" do
    board, = rich_board

    post copy_board_url(board), params: { name: "Palette Copy" }

    copy = Board.find_by!(name: "Palette Copy")
    assert_equal board.labels.count, copy.labels.count
    assert_empty copy.label_ids & board.label_ids
    assert_equal board.labels.order(:id).pluck(:color), copy.labels.order(:id).pluck(:color)
  end

  test "editing a label on the copy leaves the source board's label untouched" do
    board, = rich_board
    post copy_board_url(board), params: { name: "Divergence Copy" }
    copy = Board.find_by!(name: "Divergence Copy")

    source_label = board.labels.order(:id).first
    copied_label = copy.labels.order(:id).first
    before = { name: source_label.name, color: source_label.color }

    copied_label.update!(name: "Renamed on the copy", color: "black")

    source_label.reload
    assert_equal before[:name], source_label.name
    assert_equal before[:color], source_label.color
  end

  test "copy carries each card's full association tree" do
    board, source_card, = rich_board

    post copy_board_url(board), params: { name: "Tree Copy" }

    copied = Board.find_by!(name: "Tree Copy").lists.order(:position).first.cards.first
    assert_equal source_card.description, copied.description
    assert_equal source_card.member_ids.sort, copied.member_ids.sort
    assert_equal 1, copied.checklists.count
    assert_equal ["Item"], copied.checklists.first.checklist_items.map(&:content)
    assert_equal [false], copied.checklists.first.checklist_items.map(&:completed)
    assert copied.attachments.attached?
    assert_equal source_card.attachments.first.blob_id, copied.attachments.first.blob_id
  end

  test "copy excludes archived cards" do
    board, _card, archived = rich_board

    post copy_board_url(board), params: { name: "No Archive Copy" }

    copy = Board.find_by!(name: "No Archive Copy")
    assert_not_includes copy.lists.flat_map { |l| l.cards.map(&:title) }, archived.title
  end

  test "copy brings board members across but not favourites, and the copy is open and owned by the copier" do
    board, _card, _archived, member = rich_board

    post copy_board_url(board), params: { name: "Members Copy" }

    copy = Board.find_by!(name: "Members Copy")
    assert_equal [member.id], copy.board_users.pluck(:user_id),
                 "members carry across; the copier is the owner, not a redundant member row"
    assert_empty copy.board_favorites, "a favourite is personal — not copied"
    assert_nil copy.closed_at, "a copy is open regardless of the source"
    assert_equal @user.id, copy.user_id
  end

  test "a copy of a CLOSED board is open" do
    board, = rich_board
    board.close!

    post copy_board_url(board), params: { name: "Reopened Copy" }

    assert_nil Board.find_by!(name: "Reopened Copy").closed_at
  end

  # Sharing the blob is what proves there was no re-upload / Cloudinary round trip.
  test "avatar and background are attached and SHARE the source's blobs" do
    board, = rich_board

    post copy_board_url(board), params: { name: "Media Copy" }

    copy = Board.find_by!(name: "Media Copy")
    assert copy.avatar.attached?
    assert copy.background.attached?
    assert_equal board.avatar.blob.id, copy.avatar.blob.id, "same blob — no re-upload"
    assert_equal board.background.blob.id, copy.background.blob.id
  end

  test "card watchers are not copied" do
    board, source_card, = rich_board
    assert source_card.watched_by?(@user), "setup must leave the source card watched"

    post copy_board_url(board), params: { name: "Watchless Copy" }

    copied = Board.find_by!(name: "Watchless Copy").lists.order(:position).first.cards.first
    assert_empty copied.watchers, "a watch is a personal subscription — not copied"
  end

  # Board watchers are a personal subscription too, same reasoning as card
  # watchers above — Board#copy_to never references board_watchers at all, so
  # this is really asserting an absence rather than a strip step.
  test "board watchers are not copied" do
    board, = rich_board
    BoardWatcher.create!(board: board, user: @user)
    watcher = User.create!(email: "board-copy-watcher@example.com", password: "password")
    board.board_users.create!(user: watcher)
    BoardWatcher.create!(board: board, user: watcher)

    post copy_board_url(board), params: { name: "Board Watchless Copy" }

    copy = Board.find_by!(name: "Board Watchless Copy")
    assert_empty copy.watchers, "board watching is personal — not copied"
  end

  # --- TRAP: bulk board copy must not notify cards_created ---
  #
  # Board#copy_to calls List#copy_to per list, which calls Card#copy_to per
  # card, all at the MODEL level — CardsController#copy's cards_created
  # trigger never reaches any of it. A multi-list, multi-card board copy would
  # otherwise mean one notification per card per board watcher for one click.
  test "board copy notifies nobody for cards_created, however many cards and board watchers" do
    board, = rich_board
    watcher = User.create!(email: "board-copy-cards-created-watcher@example.com", password: "password")
    board.board_users.create!(user: watcher)
    BoardWatcher.create!(board: board, user: watcher)

    assert_no_difference -> { Notification.where(action: "cards_created").count } do
      post copy_board_url(board), params: { name: "Silent Board Copy" }
    end
  end

  # The copy logs one board event ("created this board") and no card events.
  test "copy creates NO per-card activities" do
    board, = rich_board

    assert_no_difference -> { Activity.where.not(card_id: nil).count } do
      post copy_board_url(board), params: { name: "Quiet Copy" }
    end
  end

  test "the SOURCE board is entirely unchanged by a copy" do
    board, source_card, archived, member = rich_board
    before = {
      lists: board.lists.order(:position).pluck(:id, :name, :card_limit),
      cards: board.lists.flat_map { |l| l.cards.pluck(:id) }.sort,
      labels: board.labels.order(:id).pluck(:id, :name, :color),
      card_labels: source_card.card_labels.pluck(:id).sort,
      card_members: source_card.card_members.pluck(:id).sort,
      checklists: source_card.checklists.pluck(:id).sort,
      items: source_card.checklists.flat_map { |c| c.checklist_items.pluck(:id, :completed) },
      blobs: source_card.attachments.map(&:blob_id).sort,
      board_users: board.board_users.pluck(:id, :user_id).sort,
      favourites: board.board_favorites.pluck(:id).sort,
      avatar_blob: board.avatar.blob.id,
      bg_blob: board.background.blob.id
    }

    post copy_board_url(board), params: { name: "Harmless Copy" }

    board.reload
    source_card.reload
    assert_equal before[:lists], board.lists.order(:position).pluck(:id, :name, :card_limit)
    assert_equal before[:cards], board.lists.flat_map { |l| l.cards.pluck(:id) }.sort
    assert_equal before[:labels], board.labels.order(:id).pluck(:id, :name, :color)
    assert_equal before[:card_labels], source_card.card_labels.pluck(:id).sort,
                 "the copy must own NEW card_labels, not steal the source's"
    assert_equal before[:card_members], source_card.card_members.pluck(:id).sort
    assert_equal before[:checklists], source_card.checklists.pluck(:id).sort
    assert_equal before[:items], source_card.checklists.flat_map { |c| c.checklist_items.pluck(:id, :completed) },
                 "resetting the COPY's items must not reset the source's"
    assert_equal before[:blobs], source_card.attachments.map(&:blob_id).sort
    assert_equal before[:board_users], board.board_users.pluck(:id, :user_id).sort
    assert_equal before[:favourites], board.board_favorites.pluck(:id).sort
    assert_equal before[:avatar_blob], board.avatar.blob.id
    assert_equal before[:bg_blob], board.background.blob.id
    assert archived.reload.archived?
  end

  test "a member who is not the owner can copy the board, and owns the copy" do
    board, = rich_board
    member = User.create!(email: "copier-member@example.com", password: "password")
    board.board_users.create!(user: member)
    sign_out @user
    sign_in member

    assert_difference -> { Board.count }, 1 do
      post copy_board_url(board), params: { name: "Member's Copy" }
    end

    copy = Board.find_by!(name: "Member's Copy")
    assert_equal member.id, copy.user_id, "the copy belongs to whoever made it"
    assert_not_equal board.user_id, copy.user_id
  end

  test "a user without access cannot copy the board" do
    board, = rich_board
    stranger = User.create!(email: "stranger@example.com", password: "password")
    sign_out @user
    sign_in stranger

    assert_no_difference -> { Board.count } do
      post copy_board_url(board), params: { name: "Stolen" }
    end
    assert_response :not_found
  end

  test "the copy keeps none of the seeded default lists or labels" do
    board, = rich_board

    post copy_board_url(board), params: { name: "No Defaults" }

    copy = Board.find_by!(name: "No Defaults")
    # Board's after_create seeds three lists and ten labels; a copy must bring its
    # own, not end up with both.
    assert_equal 2, copy.lists.count
    assert_not_includes copy.lists.map(&:name), "To Do"
    assert_equal board.labels.count, copy.labels.count
  end

  test "a blank name falls back to the default rather than failing" do
    board, = rich_board

    post copy_board_url(board), params: { name: "" }

    assert Board.exists?(name: "Copy of Rich Board")
  end

  # boards#copy redirects to the copy, which is self-evident confirmation — but it
  # sets a flash too, for consistency with lists#copy. Pinned so it can't be dropped.
  test "copying a board sets a flash naming the copy" do
    board, = rich_board

    post copy_board_url(board), params: { name: "Flashy Copy" }

    copy = Board.find_by!(name: "Flashy Copy")
    assert_redirected_to board_url(copy)
    assert_match(/Flashy Copy/, flash[:notice])
    assert_nil flash[:alert]
  end

  # Stars left behind by people who left a board before leaving cleared them.
  test "a starred board you no longer have access to isn't listed" do
    theirs = users(:two).boards.create!(name: "Not mine any more")
    BoardFavorite.create!(board: theirs, user: @user)

    get boards_url
    assert_response :success
    assert_no_match "Not mine any more", response.body
  end

  test "creating a board names an invited address whose account is deactivated" do
    User.create!(email: "gone2@example.com", password: "password").update!(deactivated_at: 1.day.ago)

    post boards_url, params: { board: { name: "With a leaver" }, emails: "gone2@example.com" }
    assert_match "gone2@example.com", flash[:notice]
    assert_match "deactivated", flash[:notice]
  end

  test "the edit page calls only the owner Owner" do
    member = User.create!(email: "plain_member@example.com", password: "password")
    @board.board_users.create!(user: member)
    @board.board_users.create!(user: @user) # a stray row for the owner

    get edit_board_url(@board)
    assert_select "span", text: "Owner", count: 1

    sign_in member
    get edit_board_url(@board)
    assert_response :success
    owner_row = css_select("span").select { |span| span.text.strip == "Owner" }.map { |span| span.parent.text.squish }
    assert_equal 1, owner_row.size
    assert_match @user.email, owner_row.sole
  end
end
