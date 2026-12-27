require "test_helper"

class ListsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  setup do
    @user = users(:one)
    @board = boards(:one)
    @list = lists(:one)
    sign_in @user

    # Broadcasting renders partials that can attach/deliver; keep jobs on the
    # :test adapter so nothing runs inline under transactional fixtures.
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
  end

  teardown do
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "should create list" do
    assert_difference('List.count') do
      post board_lists_url(@board), params: { list: { name: 'New List' } }
    end
    assert_redirected_to board_url(@board)
  end

  test "should not create list on a board the user has no access to" do
    other_board = boards(:two)

    assert_no_difference('List.count') do
      post board_lists_url(other_board), params: { list: { name: 'Injected List' } }
    end

    assert_response :not_found
  end

  # A double-click on Watch sends two toggles at once: both find no watch and
  # both create one. The other click's row lands after this request looked
  # (race_insert). Lookup 2 is find_or_create_by!'s own find, so the
  # uniqueness validation catches it: that raised RecordInvalid (the bug).
  # Lookup 3 is that validation, so the unique index catches the INSERT, which
  # find_or_create_by! already recovers from; kept so it stays that way.
  # Either way it's watched, once, and the menu item re-renders.
  [2, 3].each do |lookup|
    test "a double-click on list Watch keeps one watch (race at lookup #{lookup})" do
      race_insert("list_watchers", { list_id: @list.id, user_id: @user.id }, after_lookup: lookup) do
        patch toggle_watch_list_url(@list), as: :turbo_stream
      end

      assert_response :success
      assert_equal 1, ListWatcher.where(list: @list, user: @user).count
    end
  end

  test "should move list within its board" do
    list_two = @board.lists.create!(name: "List Two")

    patch move_list_url(list_two), params: { list: { position: 1 } }

    assert_response :success
    assert_equal 1, list_two.reload.position
    assert_equal 2, @list.reload.position
  end

  # A tab that missed the archive broadcast can still drag the list: it must
  # stay archived and off the board, not be slotted back in among the active
  # lists (or crash when no other list is left).
  test "moving an archived list is not found and changes nothing" do
    list_two = @board.lists.create!(name: "List Two")
    list_two.archive!

    patch move_list_url(list_two), params: { list: { position: 1 } }

    assert_response :not_found
    assert list_two.reload.archived?
    assert_nil list_two.position
    assert_equal 1, @list.reload.position
  end

  test "moving the board's only list after the rest were archived doesn't crash" do
    @list.archive!
    list_two = @board.lists.create!(name: "List Two")
    list_two.archive!

    patch move_list_url(list_two), params: { list: { position: 1 } }

    assert_response :not_found
  end

  test "should not move a list belonging to another user's board" do
    other_list = lists(:two)

    patch move_list_url(other_list), params: { list: { position: 1 } }

    assert_response :not_found
  end

  # --- a move reorders the board for everyone watching it ---
  #
  # A replace keeps the element where it is, so re-rendering every list in
  # place (what this used to broadcast) never reordered anything for other
  # viewers: the move only showed up for them after a reload. The list has to
  # be taken out and put back before its new right-hand neighbour.

  test "moving a list broadcasts it into its new place for other viewers" do
    list_two = @board.lists.create!(name: "List Two")
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch move_list_url(list_two), params: { list: { position: 1 } }
    end

    joined = broadcasts.join
    assert_match(/action="remove" target="#{ActionView::RecordIdentifier.dom_id(list_two)}"/, joined)
    assert_match(/action="before" target="#{ActionView::RecordIdentifier.dom_id(@list)}"/, joined)
    assert joined.index('action="remove"') < joined.index('action="before"'), "remove must come first"
  end

  test "moving a list to the end puts it before the new-list form" do
    list_two = @board.lists.create!(name: "List Two")
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch move_list_url(@list), params: { list: { position: 2 } }
    end

    assert_match(/action="before" target="new_list_form"/, broadcasts.join)
  end

  # Trello's list menu "Move list": a position, clamped to the board.
  test "Move list from the menu clamps the position and returns to the board" do
    list_two = @board.lists.create!(name: "List Two")

    patch move_list_url(@list), params: { list: { position: 99 }, from_menu: true }
    assert_redirected_to board_path(@board)
    assert_equal [list_two, @list], @board.reload.lists.to_a

    patch move_list_url(@list), params: { list: { position: 0 }, from_menu: true }
    assert_equal [@list, list_two], @board.reload.lists.to_a
  end

  test "move_position offers every position on the board, marking the current one" do
    @board.lists.create!(name: "List Two")
    get move_position_list_url(@list)

    assert_select "select[name='list[position]'] option", count: 2
    assert_select "option[selected]", text: "1 (current)"
  end

  test "move_position on a list you can't see is a 404" do
    get board_path(@board) # the session survives only a successful request
    get move_position_list_url(lists(:two))
    assert_response :not_found
  end

  # --- broadcast-list-create: new lists appear live for every board viewer ---

  test "create broadcasts the new list to the board's stream exactly once" do
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      post board_lists_url(@board), params: { list: { name: "Broadcast List" } }, as: :turbo_stream
    end

    assert_response :success
    new_list = List.find_by!(name: "Broadcast List")
    assert_equal 1, broadcasts.size
    # "new_list_form" is the add-list column, a sibling of the list columns
    # inside #board_lists — inserting before it lands the new list after the
    # existing lists and before the add-list affordance.
    assert_match(/turbo-stream action="before" target="new_list_form"/, broadcasts.first)
    assert_match "id=\"#{ActionView::RecordIdentifier.dom_id(new_list)}\"", broadcasts.first
    assert_match "Broadcast List", broadcasts.first
  end

  # --- archive_all_cards ---

  test "archive_all_cards archives every active card in the list" do
    list = @board.lists.create!(name: "Bulk List")
    a = list.cards.create!(title: "A")
    b = list.cards.create!(title: "B")

    patch archive_all_cards_list_url(list), as: :turbo_stream

    assert a.reload.archived?
    assert b.reload.archived?
    assert_equal 0, list.reload.active_cards.count
  end

  test "archive_all_cards leaves other lists' cards alone" do
    list = @board.lists.create!(name: "Bulk List")
    list.cards.create!(title: "Mine")
    bystander = @board.lists.create!(name: "Bystander List").cards.create!(title: "Theirs")

    patch archive_all_cards_list_url(list), as: :turbo_stream

    assert_not bystander.reload.archived?
  end

  test "archive_all_cards does not touch already-archived cards" do
    list = @board.lists.create!(name: "Bulk List")
    already = list.cards.create!(title: "Already")
    already.archive!
    archived_at = already.reload.archived_at
    active = list.cards.create!(title: "Active")

    patch archive_all_cards_list_url(list), as: :turbo_stream

    assert_equal archived_at.to_i, already.reload.archived_at.to_i, "already-archived card was re-archived"
    assert active.reload.archived?
  end

  test "archive_all_cards logs one archived activity per card" do
    list = @board.lists.create!(name: "Bulk List")
    a = list.cards.create!(title: "A")
    b = list.cards.create!(title: "B")

    assert_difference -> { Activity.where(action: "archived").count }, 2 do
      patch archive_all_cards_list_url(list), as: :turbo_stream
    end

    assert_equal 1, a.activities.where(action: "archived").count
    assert_equal 1, b.activities.where(action: "archived").count
    assert_equal @user, a.activities.find_by(action: "archived").user
  end

  test "archive_all_cards broadcasts a single full list replace, not one remove per card" do
    list = @board.lists.create!(name: "Bulk List")
    3.times { |i| list.cards.create!(title: "C#{i}") }
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch archive_all_cards_list_url(list), as: :turbo_stream
    end

    assert_equal 1, broadcasts.size
    assert_match(/turbo-stream action="replace" target="#{ActionView::RecordIdentifier.dom_id(list)}"/, broadcasts.first)
    assert_no_match(/action="remove"/, broadcasts.first)
  end

  test "archive_all_cards renders nothing for the list in the actor's own response" do
    list = @board.lists.create!(name: "Bulk List")
    list.cards.create!(title: "C")

    patch archive_all_cards_list_url(list), as: :turbo_stream

    assert_response :no_content
    assert_no_match(/#{ActionView::RecordIdentifier.dom_id(list)}/, response.body)
  end

  test "archive_all_cards on another user's list is not found" do
    other_list = lists(:two)
    card = other_list.cards.create!(title: "Untouchable")

    patch archive_all_cards_list_url(other_list), as: :turbo_stream

    assert_response :not_found
    assert_not card.reload.archived?
  end

  # --- sort ---

  test "sort by due_date orders soonest first with nulls last, and persists" do
    list = @board.lists.create!(name: "Sort List")
    no_due = list.cards.create!(title: "No due")
    late   = list.cards.create!(title: "Late",  due_date: 10.days.from_now)
    soon   = list.cards.create!(title: "Soon",  due_date: 1.day.from_now)

    patch sort_list_url(list), params: { sort: "due_date" }, as: :turbo_stream

    assert_equal %w[Soon Late No\ due], list.reload.active_cards.map(&:title)
    # Persisted, not just ordered in the response — re-read from the DB.
    assert_equal [1, 2, 3], [soon, late, no_due].map { |c| c.reload.position }
  end

  test "sort by title orders A to Z and persists" do
    list = @board.lists.create!(name: "Sort List")
    list.cards.create!(title: "cherry")
    list.cards.create!(title: "Apple")
    list.cards.create!(title: "banana")

    patch sort_list_url(list), params: { sort: "title" }, as: :turbo_stream

    assert_equal %w[Apple banana cherry], list.reload.active_cards.map(&:title)
    assert_equal [1, 2, 3], list.reload.active_cards.map(&:position)
  end

  test "sort by newest orders most-recently-created first and persists" do
    list = @board.lists.create!(name: "Sort List")
    oldest = list.cards.create!(title: "Oldest", created_at: 3.days.ago)
    middle = list.cards.create!(title: "Middle", created_at: 2.days.ago)
    newest = list.cards.create!(title: "Newest", created_at: 1.hour.ago)

    patch sort_list_url(list), params: { sort: "newest" }, as: :turbo_stream

    assert_equal %w[Newest Middle Oldest], list.reload.active_cards.map(&:title)
    assert_equal [1, 2, 3], [newest, middle, oldest].map { |c| c.reload.position }
  end

  test "sort pushes archived cards to the tail so positions stay contiguous" do
    list = @board.lists.create!(name: "Sort List")
    list.cards.create!(title: "B")
    archived = list.cards.create!(title: "A-archived")
    archived.archive!
    list.cards.create!(title: "C")

    patch sort_list_url(list), params: { sort: "title" }, as: :turbo_stream

    assert_equal %w[B C], list.reload.active_cards.map(&:title)
    assert_equal [1, 2], list.reload.active_cards.map(&:position)
    # The archived card keeps a position, but after every active one, so the
    # list's acts_as_list sequence has no duplicates or gaps.
    assert_equal 3, archived.reload.position
    assert_equal [1, 2, 3], list.cards.reload.map(&:position).sort
  end

  test "sort broadcasts a single full list replace and renders nothing for the list" do
    list = @board.lists.create!(name: "Sort List")
    2.times { |i| list.cards.create!(title: "C#{i}") }
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch sort_list_url(list), params: { sort: "title" }, as: :turbo_stream
    end

    assert_response :no_content
    assert_equal 1, broadcasts.size
    assert_match(/turbo-stream action="replace" target="#{ActionView::RecordIdentifier.dom_id(list)}"/, broadcasts.first)
    assert_no_match(/#{ActionView::RecordIdentifier.dom_id(list)}/, response.body)
  end

  test "sort rejects an unknown sort key without reordering anything" do
    list = @board.lists.create!(name: "Sort List")
    b = list.cards.create!(title: "B")
    a = list.cards.create!(title: "A")

    patch sort_list_url(list), params: { sort: "'; DROP TABLE cards; --" }, as: :turbo_stream

    assert_response :unprocessable_entity
    assert_equal [1, 2], [b, a].map { |c| c.reload.position }
  end

  test "sort on another user's list is not found" do
    other_list = lists(:two)

    patch sort_list_url(other_list), params: { sort: "title" }, as: :turbo_stream

    assert_response :not_found
  end

  # --- card_limit via #update ---

  test "update sets a card limit" do
    patch list_url(@list), params: { list: { card_limit: 5 } }, as: :turbo_stream

    assert_response :success
    assert_equal 5, @list.reload.card_limit
  end

  test "update clears a card limit" do
    @list.update!(card_limit: 5)

    patch list_url(@list), params: { list: { card_limit: "" } }, as: :turbo_stream

    assert_response :success
    assert_nil @list.reload.card_limit
  end

  test "update rejects a non-positive card limit" do
    patch list_url(@list), params: { list: { card_limit: 0 } }, as: :turbo_stream

    # 200 for the turbo_stream branch is deliberate — see #update's comment: the
    # WIP form is frame-targeted, and Turbo drops a 4xx turbo-stream response for
    # a frame-targeted submission, so a 422 here would show the user nothing.
    # The HTML branch still returns 422 (covered below).
    assert_response :success
    assert_nil @list.reload.card_limit
  end

  # --- #update broadcasts: renames and WIP limits are live ---
  #
  # Broadcast target is the list's existing header frame — the same frame the
  # inline rename already replaces in the actor's own response, so this is one
  # mechanism rather than a second targeting scheme. `replace` is by id and
  # idempotent, so the actor receiving both their response and this broadcast
  # can't duplicate anything (unlike append/before).

  test "update broadcasts exactly one header replace when the name changes" do
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch list_url(@list), params: { list: { name: "Renamed Live" } }, as: :turbo_stream
    end

    assert_response :success
    assert_equal "Renamed Live", @list.reload.name
    assert_equal [["replace", "header_list_#{@list.id}"]], broadcast_targets(broadcasts)
    assert_match(/Renamed Live/, broadcast_for(broadcasts, "header_list_#{@list.id}"))
  end

  test "update broadcasts exactly one header replace when the card limit changes" do
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch list_url(@list), params: { list: { card_limit: 5 } }, as: :turbo_stream
    end

    assert_response :success
    assert_equal 5, @list.reload.card_limit
    assert_equal [["replace", "header_list_#{@list.id}"]], broadcast_targets(broadcasts)
    # The pill rides along inside the header frame, so viewers see the new limit.
    assert_match(/id="list_#{@list.id}_card_count"/, broadcast_for(broadcasts, "header_list_#{@list.id}"))
  end

  test "a failed update broadcasts nothing" do
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      patch list_url(@list), params: { list: { card_limit: 0 } }, as: :turbo_stream
    end

    # 200, not 422 — frame-targeted turbo_stream error render; see #update.
    assert_response :success
    assert_empty broadcasts, "an invalid update must not broadcast a header"
  end

  # --- failure branches must not 500 on a turbo-stream-only request ---
  #
  # `render :edit` looks up a template in the REQUEST's formats. lists/edit exists
  # only as HTML, so a request whose Accept is turbo-stream ALONE finds nothing and
  # raises MissingTemplate. A normal Turbo form submission sends
  # "text/vnd.turbo-stream.html, text/html, ..." and falls through to the HTML
  # template, which is exactly why this stayed invisible from the UI.
  #
  # NOTE: `as: :turbo_stream` does NOT reproduce it — that still resolves to HTML.
  # The bug needs the bare Accept header, so these tests set it explicitly.
  TURBO_STREAM_ONLY = { "Accept" => "text/vnd.turbo-stream.html" }.freeze

  test "update with an invalid card_limit does not raise for a turbo-stream-only request" do
    patch list_url(@list), params: { list: { card_limit: 0 } }, headers: TURBO_STREAM_ONLY

    # 200, not 422: both entry points sit inside the list header frame, and Turbo
    # discards a 4xx turbo-stream response for a frame-targeted submission.
    assert_response :success
    assert_nil @list.reload.card_limit
    assert_match(/turbo-stream/, response.body)
    assert_match(/must be greater than 0/, response.body, "the error must actually reach the user")
  end

  test "update with a blank name does not raise for a turbo-stream-only request" do
    original = @list.name

    patch list_url(@list), params: { list: { name: "" } }, headers: TURBO_STREAM_ONLY

    assert_response :success
    assert_equal original, @list.reload.name
    assert_match(/can&#39;t be blank|can't be blank/, response.body)
  end

  # Trello shows every list's card count in its header; a WIP limit turns it
  # into count/limit.
  test "the board shows a list's card count even with no limit set" do
    @list.update!(card_limit: nil)
    active = @list.active_cards.count

    get board_url(@board)

    assert_select "#list_#{@list.id}_card_count:not(.hidden)", text: active.to_s
  end

  test "a list with a limit shows count/limit" do
    @list.update!(card_limit: 9)

    get board_url(@board)

    assert_select "#list_#{@list.id}_card_count[data-card-limit-state=ok]", text: "#{@list.active_cards.count}/9"
  end

  # Trello's "Move all cards in this list".
  test "move_all_cards moves the active cards, in order, to the bottom of the target list" do
    target = @board.lists.create!(name: "Target")
    target.cards.create!(title: "Already there")
    a = @list.cards.create!(title: "A")
    b = @list.cards.create!(title: "B")
    kept = @list.cards.create!(title: "Archived").tap(&:archive!)

    patch move_all_cards_list_url(@list), params: { target_list_id: target.id }, as: :turbo_stream

    assert_response :success
    titles = target.reload.active_cards.order(:position).pluck(:title)
    assert_equal "Already there", titles.first
    assert_equal [a.title, b.title], titles.last(2)
    assert_empty @list.reload.active_cards
    assert_equal @list.id, kept.reload.list_id
  end

  # Every move shifts the other rows' positions, so a card loaded before the
  # loop carries a stale one. Only visible when the target starts empty.
  test "move_all_cards numbers the cards 1, 2, 3… in an empty list" do
    source = @board.lists.create!(name: "Source")
    target = @board.lists.create!(name: "Empty")
    %w[A B C D].each { |title| source.cards.create!(title: title) }
    kept   = source.cards.create!(title: "Archived").tap(&:archive!)

    patch move_all_cards_list_url(source), params: { target_list_id: target.id }, as: :turbo_stream

    assert_equal [["A", 1], ["B", 2], ["C", 3], ["D", 4]], target.cards.order(:position).pluck(:title, :position)
    assert_equal 1, kept.reload.position
  end

  test "move_cards lists the board's other lists as targets" do
    target = @board.lists.create!(name: "Target")
    get move_cards_list_url(@list)

    assert_response :success
    assert_select "button", text: "Target"
    assert_select "button", text: @list.name, count: 0
  end

  test "archive and unarchive a list" do
    patch archive_list_url(@list), as: :turbo_stream
    assert @list.reload.archived?
    assert_not_includes @board.reload.lists, @list

    patch unarchive_list_url(@list, from_archive: true)
    # 303, not 302: after a PATCH the follow-up must be a GET, or a client
    # that keeps the method re-sends PATCH to the page (seen in live QA).
    assert_response :see_other
    assert_redirected_to archive_board_path(@board, tab: "lists")
    assert_not @list.reload.archived?
  end

  test "archiving a list you can't see is a 404" do
    patch archive_list_url(lists(:two)), as: :turbo_stream
    assert_response :not_found
    assert_not lists(:two).reload.archived?
  end

  test "move_all_cards won't move into a list on another board" do
    foreign = lists(:two) # boards(:two)
    card = @list.cards.create!(title: "Stays")

    patch move_all_cards_list_url(@list), params: { target_list_id: foreign.id }, as: :turbo_stream

    assert_response :not_found
    assert_equal @list.id, card.reload.list_id
  end

  test "a failed turbo-stream update restores the header rather than the rejected value" do
    @list.update!(card_limit: 4)

    patch list_url(@list), params: { list: { card_limit: -3 } }, headers: TURBO_STREAM_ONLY

    assert_response :success
    # The header frame is re-rendered from the DB, so the rejected value is
    # discarded rather than left half-applied on screen.
    assert_match(/target="header_list_#{@list.id}"/, response.body)
    assert_match(/id="list_#{@list.id}_card_count"/, response.body)
    assert_equal 4, @list.reload.card_limit
  end

  test "update with an invalid card_limit still re-renders the form with 422 for an HTML request" do
    patch list_url(@list), params: { list: { card_limit: 0 } }, headers: { "Accept" => "text/html" }

    # HTML form re-render keeps 422 — Turbo needs a 4xx to re-render a form.
    assert_response :unprocessable_entity
    assert_nil @list.reload.card_limit
  end

  # --- header rendering of the WIP limit ---

  test "list header shows no card count when no limit is set" do
    @list.update!(card_limit: nil)

    get board_url(@board)

    assert_response :success
    assert_no_match(/data-card-limit-state/, response.body)
  end

  test "list header shows count over limit in the normal state when at or under the limit" do
    list = @board.lists.create!(name: "Limit List", card_limit: 2)
    2.times { |i| list.cards.create!(title: "C#{i}") }

    get board_url(@board)

    assert_response :success
    assert_match(/data-card-limit-state="ok"/, response.body)
    assert_match(/2\s*\/\s*2/, response.body)
  end

  test "list header shows the over-limit warning state when the limit is exceeded" do
    list = @board.lists.create!(name: "Limit List", card_limit: 2)
    3.times { |i| list.cards.create!(title: "C#{i}") }

    get board_url(@board)

    assert_response :success
    assert_match(/data-card-limit-state="over"/, response.body)
    assert_match(/3\s*\/\s*2/, response.body)
    over_pill = response.body[/<[^>]*data-card-limit-state="over"[^>]*>/]
    assert_match(/danger-fg/, over_pill, "over-limit pill must use the danger-fg token")
  end

  test "creating a card past the soft limit still works" do
    list = @board.lists.create!(name: "Limit List", card_limit: 2)
    2.times { |i| list.cards.create!(title: "C#{i}") }

    assert_difference -> { list.cards.count }, 1 do
      post list_cards_url(list), params: { card: { title: "Over the limit" } }, as: :turbo_stream
    end

    assert_response :success
  end

  test "create response resets the form but does not itself render the new list (anti double-render)" do
    post board_lists_url(@board), params: { list: { name: "No Dup List" } }, as: :turbo_stream

    assert_response :success
    new_list = List.find_by!(name: "No Dup List")
    assert_no_match(/id="#{ActionView::RecordIdentifier.dom_id(new_list)}"/, response.body)
    assert_match(/turbo-stream action="replace" target="new_list_form"/, response.body)
    assert_match "Add another list", response.body
  end

  # --- #copy (list ⋯ menu) ---
  #
  # Same board only. Active cards only. One broadcast for the whole populated
  # column, and no per-card activity (see the note above Card#copy_to).

  def populated_list
    list = @board.lists.create!(name: "Source", card_limit: 4)
    card = list.cards.create!(title: "Rich card", description: "Body")
    card.labels << labels(:one)
    card.members << @user
    cl = card.checklists.create!(title: "Steps", position: 1)
    cl.checklist_items.create!(content: "Done item", completed: true, position: 1)
    cl.checklist_items.create!(content: "Open item", completed: false, position: 2)
    card.attachments.attach(io: File.open(Rails.root.join("test/fixtures/files/test.png")),
                            filename: "test.png", content_type: "image/png")
    archived = list.cards.create!(title: "Archived card")
    archived.archive!
    [list, card, archived]
  end

  test "copy duplicates the list name from the submitted value" do
    list, = populated_list

    assert_difference -> { @board.lists.count }, 1 do
      post copy_list_url(list), params: { name: "Renamed copy" }, as: :turbo_stream
    end

    assert_response :success
    assert_equal "Renamed copy", @board.lists.order(:position).last.name
  end

  test "copy falls back to the source name when none is submitted" do
    list, = populated_list

    post copy_list_url(list), as: :turbo_stream

    assert_equal "Source", @board.lists.order(:position).last.name
  end

  test "copy carries the card_limit across" do
    list, = populated_list

    post copy_list_url(list), params: { name: "With limit" }, as: :turbo_stream

    assert_equal 4, @board.lists.order(:position).last.card_limit
  end

  test "copy duplicates every active card with its full association tree" do
    list, source_card, = populated_list

    post copy_list_url(list), params: { name: "Full copy" }, as: :turbo_stream

    copy = @board.lists.order(:position).last
    assert_equal 1, copy.cards.count, "only the active card comes across"
    copied = copy.cards.first

    assert_equal source_card.title, copied.title
    assert_equal source_card.description, copied.description
    assert_equal source_card.label_ids.sort, copied.label_ids.sort
    assert_equal source_card.member_ids.sort, copied.member_ids.sort

    assert_equal 1, copied.checklists.count
    items = copied.checklists.first.checklist_items
    assert_equal ["Done item", "Open item"].sort, items.map(&:content).sort
    assert items.all? { |i| i.completed == false }, "checklist items reset to incomplete"

    assert copied.attachments.attached?
    assert_equal source_card.attachments.first.blob_id, copied.attachments.first.blob_id,
                 "attachments share the source's blob — no re-upload"
  end

  test "copy excludes archived cards" do
    list, _source_card, archived = populated_list

    post copy_list_url(list), params: { name: "No archive" }, as: :turbo_stream

    copy = @board.lists.order(:position).last
    assert_not_includes copy.cards.map(&:title), archived.title
    assert_equal 1, copy.cards.count
  end

  # The join-stealing failure mode: building the copy's joins must never move the
  # source's rows.
  test "copy leaves the SOURCE list completely unchanged" do
    list, source_card, archived = populated_list
    before = {
      cards: list.cards.order(:id).pluck(:id),
      labels: source_card.label_ids.sort,
      members: source_card.member_ids.sort,
      card_labels: source_card.card_labels.pluck(:id).sort,
      card_members: source_card.card_members.pluck(:id).sort,
      checklists: source_card.checklists.pluck(:id).sort,
      items: source_card.checklists.flat_map { |c| c.checklist_items.pluck(:id) }.sort,
      item_completed: source_card.checklists.flat_map { |c| c.checklist_items.order(:position).pluck(:completed) },
      blobs: source_card.attachments.map(&:blob_id).sort,
      name: list.name,
      limit: list.card_limit
    }

    post copy_list_url(list), params: { name: "Copy" }, as: :turbo_stream

    list.reload
    source_card.reload
    assert_equal before[:cards], list.cards.order(:id).pluck(:id)
    assert_equal before[:labels], source_card.label_ids.sort
    assert_equal before[:members], source_card.member_ids.sort
    assert_equal before[:card_labels], source_card.card_labels.pluck(:id).sort,
                 "the copy must own NEW card_labels, not steal the source's"
    assert_equal before[:card_members], source_card.card_members.pluck(:id).sort
    assert_equal before[:checklists], source_card.checklists.pluck(:id).sort
    assert_equal before[:items], source_card.checklists.flat_map { |c| c.checklist_items.pluck(:id) }.sort
    assert_equal before[:item_completed],
                 source_card.checklists.flat_map { |c| c.checklist_items.order(:position).pluck(:completed) },
                 "resetting the COPY's items must not reset the source's"
    assert_equal before[:blobs], source_card.attachments.map(&:blob_id).sort
    assert_equal before[:name], list.name
    assert_equal before[:limit], list.card_limit
    assert archived.reload.archived?
  end

  # Was "lands last on the board". Appending put the copy at the far end, which on a
  # board with several lists is off-screen — so a user had no visible evidence the
  # copy happened. It now lands immediately after the source (Trello's behaviour),
  # via acts_as_list's insert_at.
  test "the copy is positioned immediately after the source list" do
    list, = populated_list
    after = @board.lists.create!(name: "Comes after")
    last  = @board.lists.create!(name: "Comes last")
    before_order = @board.lists.order(:position).map(&:name)
    assert_equal ["MyString", "Source", "Comes after", "Comes last"], before_order,
                 "fixture order assumption for this test"

    post copy_list_url(list), params: { name: "The copy" }, as: :turbo_stream

    order = @board.lists.order(:position).map(&:name)
    assert_equal "The copy", order[order.index("Source") + 1],
                 "the copy must sit directly after its source"
    assert_equal ["MyString", "Source", "The copy", "Comes after", "Comes last"], order
    # The lists that were already there keep their relative order — insert_at must
    # shift them down, not reshuffle them.
    assert_equal before_order, order - ["The copy"]
    assert_equal [1, 2, 3, 4, 5], @board.lists.order(:position).map(&:position),
                 "positions stay a clean 1..n sequence after the shift"
    assert_equal after.id, @board.lists.order(:position).to_a[3].id
    assert_equal last.id, @board.lists.order(:position).to_a[4].id
  end

  test "copying the LAST list still lands the copy right after it" do
    list, = populated_list
    @board.lists.create!(name: "Middle")
    list.update!(position: @board.lists.maximum(:position) + 1)

    post copy_list_url(list), params: { name: "Trailing copy" }, as: :turbo_stream

    order = @board.lists.order(:position).map(&:name)
    assert_equal "Trailing copy", order.last
    assert_equal "Source", order[-2]
  end

  test "copy broadcasts exactly ONE list insert, not one per card" do
    list, = populated_list
    list.cards.create!(title: "Second card")
    list.cards.create!(title: "Third card")
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      post copy_list_url(list), params: { name: "One broadcast" }, as: :turbo_stream
    end

    # AFTER the source, not before new_list_form (the far end of the board). The
    # DB position and the broadcast insertion point have to agree, or a reload
    # shows the copy in one place and every live viewer sees it in another — which
    # is exactly what shipped before this was caught in the browser.
    target = ActionView::RecordIdentifier.dom_id(list)
    assert_equal [["after", target]], broadcast_targets(broadcasts)
    body = broadcast_for(broadcasts, target)
    assert_match(/One broadcast/, body)
    # The single insert carries the cards with it — that's why one is enough.
    assert_match(/Rich card/, body)
    assert_match(/Second card/, body)
    assert_match(/Third card/, body)
  end

  # The DOM insertion point must agree with the persisted position. This asserts the
  # pairing directly rather than trusting each half separately.
  test "the broadcast inserts after the same list the copy is positioned after" do
    list, = populated_list
    @board.lists.create!(name: "Follows the source")
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)

    broadcasts = capture_broadcasts(stream_name) do
      post copy_list_url(list), params: { name: "Agreement check" }, as: :turbo_stream
    end

    action, target = broadcast_targets(broadcasts).first
    assert_equal "after", action
    assert_equal ActionView::RecordIdentifier.dom_id(list), target

    order = @board.lists.order(:position).to_a
    copy = List.find_by!(name: "Agreement check")
    assert_equal list.id, order[order.index(copy) - 1].id,
                 "the row the broadcast inserts after must be the row the copy follows in the DB"
  end

  # The anti-double-render property has to survive the flash being added. It used to
  # be asserted as "the new list's NAME doesn't appear", which the flash now
  # legitimately breaks (it names the copy — that's the point). Tightened to what
  # the property actually means: no list markup and no card markup, only the flash.
  test "the actor's own copy response contains the flash and NO list markup" do
    list, = populated_list
    list.cards.create!(title: "Second card")

    post copy_list_url(list), params: { name: "Actor check" }, as: :turbo_stream

    assert_response :success

    # Exactly one stream, and it targets the flash slot.
    assert_equal 1, response.body.scan(/<turbo-stream /).size
    assert_match(/<turbo-stream action="replace" target="flash"/, response.body)

    # No list column, no list header, no cards — the broadcast delivers all of that,
    # and rendering it here too would insert the list twice for the actor.
    assert_no_match(/turbo-frame id="list_/, response.body)
    assert_no_match(/turbo-frame id="header_list_/, response.body)
    assert_no_match(/turbo-frame id="card_/, response.body)
    assert_no_match(/Rich card/, response.body)
    assert_no_match(/Second card/, response.body)
  end

  test "the actor's copy response flash names the new list" do
    list, = populated_list

    post copy_list_url(list), params: { name: "Named in the flash" }, as: :turbo_stream

    assert_response :success
    assert_match(/List copied as &quot;Named in the flash&quot;\./, response.body)
    # notice, not alert — so it inherits shared/_flash's 5s auto-dismiss.
    assert_match(/data-flash-timeout-value="5000"/, response.body)
    assert_no_match(/role="alert"/, response.body)
  end

  # The thing the user thought was broken. It was always working; confirm it still is
  # now that the confirmation exists.
  test "the submitted name really is applied to the copy" do
    list, = populated_list

    post copy_list_url(list), params: { name: "Definitely renamed" }, as: :turbo_stream

    assert List.exists?(board: @board, name: "Definitely renamed")
    assert_equal "Source", list.reload.name, "the source keeps its own name"
  end

  # A 20-card list copy writing 20 "copied this card from…" rows would flood the
  # board feed. The copy leaves one board event instead ("added <copy> to this
  # board", Board#log_activity), so count card events only.
  test "copy creates NO per-card activities" do
    list, = populated_list
    list.cards.create!(title: "Second card")

    assert_no_difference -> { Activity.where.not(card_id: nil).count } do
      post copy_list_url(list), params: { name: "Quiet copy" }, as: :turbo_stream
    end
  end

  # --- TRAP 3: bulk list copy must not notify cards_created ---
  #
  # List#copy_to calls Card#copy_to per card at the MODEL level, so
  # CardsController#copy's cards_created trigger never reaches it — a 20-card
  # list copy would otherwise mean 20 notifications per board watcher for one
  # click. Same reasoning, same shape, as "archive_all_cards notifies nobody"
  # above: this test is what pins the trigger's placement.
  test "copy notifies nobody for cards_created, however many cards and board watchers" do
    list, = populated_list
    list.cards.create!(title: "Second card")
    watcher = User.create!(email: "list-copy-watcher@example.com", password: "password")
    @board.board_users.create!(user: watcher)
    BoardWatcher.create!(board: @board, user: watcher)

    assert_no_difference -> { Notification.where(action: "cards_created").count } do
      post copy_list_url(list), params: { name: "Silent copy" }, as: :turbo_stream
    end
  end

  test "copying an empty list works" do
    empty = @board.lists.create!(name: "Empty")

    assert_difference -> { @board.lists.count }, 1 do
      post copy_list_url(empty), params: { name: "Empty copy" }, as: :turbo_stream
    end

    assert_response :success
    copy = @board.lists.order(:position).last
    assert_equal "Empty copy", copy.name
    assert_equal 0, copy.cards.count
  end

  test "copy is scoped: a list on a board the user cannot reach 404s" do
    foreign = lists(:two)

    assert_no_difference -> { List.count } do
      post copy_list_url(foreign), params: { name: "Hijacked" }, as: :turbo_stream
    end
    assert_response :not_found
  end

  test "copy stays on the same board" do
    list, = populated_list

    post copy_list_url(list), params: { name: "Same board" }, as: :turbo_stream

    copy = List.find_by!(name: "Same board")
    assert_equal @board.id, copy.board_id
  end

  # --- TRAP 2: bulk archive must not notify ---
  #
  # cards#archive notifies the card's subscribers. This action archives every card
  # in the list by calling card.archive! on the MODEL, so it never reaches that
  # controller action — N cards would otherwise mean N notifications per subscriber
  # for one click. This test is what pins the trigger's placement: move it into
  # Card#archive! or a model callback and this fails.
  test "archive_all_cards notifies nobody, however many cards and subscribers" do
    list = @board.lists.create!(name: "Bulk archive")
    member = User.create!(email: "bulk-member@example.com", password: "password")
    watcher = User.create!(email: "bulk-watcher@example.com", password: "password")
    @board.board_users.create!(user: member)
    @board.board_users.create!(user: watcher)

    3.times do |i|
      card = list.cards.create!(title: "Bulk #{i}")
      card.members << member
      CardWatcher.create!(card: card, user: watcher)
    end

    assert_no_difference -> { Notification.count } do
      patch archive_all_cards_list_url(list), as: :turbo_stream
    end

    assert_response :success
    assert_equal 0, list.reload.active_cards.count, "the bulk archive itself must still have happened"
    assert_equal 3, list.archived_cards.count
    # The per-card activity trail is unchanged — that IS wanted for bulk archive.
    assert_equal 3, Activity.where(action: "archived").count
  end

  # Only the person who clicked saw it go: anyone else kept a list whose every
  # card answered 404.
  test "destroying a list removes it for everyone viewing the board" do
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @board)
    broadcasts = capture_broadcasts(stream_name) { delete list_url(@list), as: :turbo_stream }

    assert_includes broadcast_targets(broadcasts), ["remove", "list_#{@list.id}"]
  end

  test "the Copy list form says where the copy really goes" do
    get board_url(@board)
    assert_no_match "to the end of the board", response.body
    assert_match "next to this one", response.body
  end

  test "sending a list back to the board takes the same queries however many cards it has" do
    counts = [2, 6].map do |size|
      list = @board.lists.create!(name: "Shelved #{size}")
      size.times do |n|
        card = list.cards.create!(title: "Card #{n}")
        card.labels << @board.labels.create!(name: "L#{size}-#{n}", color: "red")
        card.members << @user
        card.checklists.create!(title: "Steps").checklist_items.create!(content: "One")
      end
      list.archive!
      sign_in @user
      count_queries { patch unarchive_list_url(list) }
    end
    assert_equal counts.first, counts.last
  end
end
