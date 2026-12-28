require "test_helper"

class NotificationsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  # Notification creation broadcasts via a Turbo Streams job — see
  # NotificationTest for why this needs the :test adapter under
  # transactional fixtures + the app's default :async adapter.
  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test

    @user = users(:one)
    @card = cards(:one)
    sign_in @user
  end

  teardown do
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "read_all marks every unread notification read and zeroes the unread count" do
    3.times do
      Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")
    end
    assert_equal 3, @user.notifications.unread.count

    patch read_all_notifications_url, as: :turbo_stream

    assert_response :success
    assert_equal 0, @user.notifications.unread.count
  end

  test "read marks the single notification read and redirects to its card" do
    notification = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")

    get read_notification_url(notification)

    assert_redirected_to card_path(@card)
    assert notification.reload.read_at.present?
  end

  # The click-through link targets data-turbo-frame="modal" (see the test
  # above), so its response only ever replaces the modal frame — the top
  # nav's badge, which lives outside that frame, never sees the response.
  # Without this broadcast, the badge would stay stuck at its pre-click
  # count until the user happens to navigate elsewhere or reload.
  test "read broadcasts the decremented badge to the recipient's own stream" do
    notification = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")
    Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")
    assert_equal 2, @user.notifications.unread.count

    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @user)
    broadcasts = capture_broadcasts(stream_name) do
      get read_notification_url(notification)
    end

    assert_equal 1, broadcasts.size
    assert_match(/turbo-stream action="replace" target="notifications_badge"/, broadcasts.first)
    assert_match(/>\s*1\s*</, broadcasts.first)
  end

  test "read does not re-broadcast when the notification was already read" do
    notification = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card", read_at: Time.current)

    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @user)
    broadcasts = capture_broadcasts(stream_name) do
      get read_notification_url(notification)
    end

    assert_equal 0, broadcasts.size
  end

  test "each notification row targets the modal frame, same as every other card-open link" do
    Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")

    get notifications_url

    assert_response :success
    # data-turbo-frame="modal" is what every other card-open link uses (see
    # cards/_card.html.erb) — it swaps the layout's placeholder "modal"
    # frame with the response's populated modal content, leaving the rest
    # of the current page untouched, and still updates the URL. Plain
    # data-turbo-frame="_top" (a prior version of this file) instead did a
    # full top-level <body> replace: since cards/show.html.erb's modal
    # frame renders nested inside the standard layout (which also carries
    # its own empty "modal" placeholder), a full-body replace leaves two
    # elements with id="modal" for Turbo to reconcile at once, which
    # rendered blank until a hard reload (confirmed in the browser).
    row_link_tag = response.body[%r{<a[^>]*href="/notifications/\d+/read"[^>]*>}]
    assert row_link_tag, "expected a notification row <a href=\".../read\"> tag in the response"
    assert_match 'data-turbo-frame="modal"', row_link_tag
    # data-turbo-prefetch="false" — without it, merely hovering a row
    # prefetches (GETs) the read endpoint, marking it read and dropping the
    # badge before the user actually clicks anything.
    assert_match 'data-turbo-prefetch="false"', row_link_tag
  end

  test "index feed query count is fixed-cost and does not grow with notification count" do
    small = count_queries_for_index(notification_count: 3)
    large = count_queries_for_index(notification_count: 12)

    # 10 -> 17. The feed now names each notification's card with its board and
    # list and shows the actor's avatar: notifiable is polymorphic, so cards
    # (direct, and via comments), lists, boards, actors and their avatars are
    # each preloaded in one IN query per type (NotificationsController#preload!),
    # a fixed set however many notifications there are; the equality below
    # proves it. It also fixed a real N+1 (each comment's card was loaded per
    # row). The layout this test renders adds the search dropdown's recent
    # boards with their covers (fixed cost, see BoardsControllerTest).
    assert_operator small, :<=, 17
    assert_equal small, large, "notifications#index query count must not grow with notification count (N+1 regression)"
  end

  # The badge counts every unread notification, and the popover hides read ones
  # by default, so newer read ones mustn't push an older unread one out.
  test "older unread notifications stay in the feed behind newer read ones" do
    Notification.where(recipient: @user).delete_all
    old = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card", created_at: 2.days.ago)
    newer = Array.new(20) do |i|
      Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card",
                           created_at: (i + 1).minutes.ago, read_at: Time.current)
    end

    get notifications_url

    assert_select "#notification_#{old.id}"
    ids = css_select("[id^=notification_]").map { |row| row["id"][/\Anotification_(\d+)\z/, 1]&.to_i }.compact
    assert_equal newer.first(14).map(&:id) + [old.id], ids, "15 rows, newest first"
  end

  test "an actor-less due_soon notification renders the card title instead of a blank/Someone actor" do
    Notification.create!(recipient: @user, actor: nil, notifiable: @card, action: "due_soon")

    get notifications_url

    assert_response :success
    assert_select "p", text: "#{@card.title} is due soon"
  end

  # --- orphaned notifiable must never take the bell down ---
  #
  # `delete` (not `destroy`) skips callbacks, so it leaves the notification row
  # behind exactly the way a pre-cascade destroy or a raw SQL delete would. The
  # cascade stops NEW orphans; this guard is what survives the ones already in a
  # database. Both matter — hence tests for both.
  #
  # Note the crash needs a nil actor: the partial reads
  # `actor&.display_name || notification.card.title`, so with an actor present
  # the `||` short-circuits and the missing card is never touched. due_soon is
  # delivered with actor: nil, so this is a reachable path, not a contrived one.

  test "index survives a notification whose card was deleted without callbacks" do
    card = @card.list.cards.create!(title: "Doomed Card")
    Notification.create!(recipient: @user, actor: nil, notifiable: card, action: "due_soon")
    Card.where(id: card.id).delete_all

    get notifications_url

    assert_response :success
  end

  test "index survives a notification whose comment was deleted without callbacks" do
    comment = @card.comments.create!(user: users(:two), content: "Doomed comment")
    Notification.create!(recipient: @user, actor: nil, notifiable: comment, action: "mention")
    Comment.where(id: comment.id).delete_all

    get notifications_url

    assert_response :success
  end

  test "index still renders the healthy notifications alongside an orphaned one" do
    card = @card.list.cards.create!(title: "Doomed Card 2")
    Notification.create!(recipient: @user, actor: nil, notifiable: card, action: "due_soon")
    Card.where(id: card.id).delete_all

    Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")

    get notifications_url

    assert_response :success
    # One bad row must not swallow the rest of the feed.
    assert_select "p", text: "#{users(:two).display_name} added you to this card"
    assert_no_match(/Doomed Card 2/, response.body)
  end

  test "an orphaned notification is not rendered as a row" do
    card = @card.list.cards.create!(title: "Doomed Card 3")
    orphan = Notification.create!(recipient: @user, actor: nil, notifiable: card, action: "due_soon")
    Card.where(id: card.id).delete_all

    get notifications_url

    assert_response :success
    assert_no_match(/#{read_notification_path(orphan)}/, response.body,
                    "an orphan has nowhere to click through to, so it must not render a link")
  end

  test "clicking through an orphaned notification does not raise" do
    card = @card.list.cards.create!(title: "Doomed Card 4")
    orphan = Notification.create!(recipient: @user, actor: nil, notifiable: card, action: "due_soon")
    Card.where(id: card.id).delete_all

    get read_notification_url(orphan)

    # Nowhere to land, so it can't be a redirect-to-card; what matters is that
    # it doesn't 500 on card_path(nil).
    assert_response :redirect
  end

  test "a normal page render fires only the unread-count query, not the feed query" do
    5.times do
      Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")
    end

    get card_url(@card)

    assert_response :success
    # The badge count renders inline on every page; the lazy turbo-frame src
    # points at notifications_path but must not be fetched during this
    # request — it's client-fetched only when the frame becomes visible.
    assert_match(/id="notifications_badge"/, response.body)
    assert_match %r{<turbo-frame id="notifications_list"[^>]*loading="lazy"}, response.body
  end

  private

  def count_board_notification_queries(count)
    user = User.create!(email: "board_notes_#{count}@example.com", password: "password")
    count.times do |i|
      board = users(:two).boards.create!(name: "Board #{i}")
      Notification.create!(recipient: user, actor: users(:two), notifiable: board, action: "added_to_board")
    end
    sign_in user
    count_queries { get notifications_url }
  end

  def count_queries_for_index(notification_count:)
    user = User.create!(email: "notif_perf_#{notification_count}@example.com", password: "password")
    sign_in user

    # Every notification on its own card, board and actor (with a photo), half
    # of them about a comment: the feed now names each card's board and list
    # and shows the actor's avatar, so any per-row lookup shows up as growth.
    notification_count.times do |i|
      actor = User.create!(email: "notif_actor_#{notification_count}_#{i}@example.com", password: "password", name: "Actor #{i}")
      actor.avatar.attach(io: File.open(Rails.root.join("test/fixtures/files/test.png")), filename: "a.png", content_type: "image/png")
      board = user.boards.create!(name: "Perf board #{i}")
      card = board.lists.create!(name: "L", position: 1).cards.create!(title: "Perf card #{i}", position: 1)
      notifiable = i.even? ? card : card.comments.create!(user: actor, content: "Comment #{i}")
      Notification.create!(recipient: user, actor: actor, notifiable: notifiable, action: i.even? ? "added_to_card" : "comment")
    end

    result = count_queries { get notifications_url }
    assert_response :success
    sign_out user
    result
  end

  # --- Trello's notifications popover (2026-12-21) ---

  test "each notification sits under its card, which names the board and list" do
    board = @user.boards.create!(name: "Roadmap")
    card = board.lists.create!(name: "Doing", position: 1).cards.create!(title: "Ship the thing", position: 1)
    Notification.create!(recipient: @user, actor: users(:two), notifiable: card, action: "added_to_card")

    get notifications_url

    assert_select "[data-notification-card]", 1 do
      assert_select "*", text: "Ship the thing"
      assert_select "*", text: "Roadmap: Doing"
    end
  end

  test "notifications on the same card in a row share one card heading" do
    2.times { Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card") }

    get notifications_url

    assert_select "[data-notification-card]", 1
    assert_select "[data-notification-read]", 2
  end

  test "a comment notification shows the comment's text and the actor's avatar" do
    comment = @card.comments.create!(user: users(:two), content: "Looks good to me")
    Notification.create!(recipient: @user, actor: users(:two), notifiable: comment, action: "comment")

    get notifications_url

    assert_select "[data-notification-read]", text: /Looks good to me/
    assert_select "[data-notification-read] [data-avatar], [data-notification-read] img, [data-notification-read] .rounded-full", minimum: 1
  end

  test "toggle_read flips one notification between read and unread, like Trello's dot" do
    n = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")

    patch toggle_read_notification_url(n), as: :turbo_stream
    assert_response :success
    assert n.reload.read?
    assert_match %(target="#{ActionView::RecordIdentifier.dom_id(n)}"), response.body

    patch toggle_read_notification_url(n), as: :turbo_stream
    assert_not n.reload.read?
  end

  test "each row has a Mark read / Mark unread button" do
    unread = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")
    read = Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "comment", read_at: 1.hour.ago)

    get notifications_url

    assert_select "form[action=?] button[aria-label=?]", toggle_read_notification_path(unread), "Mark read"
    assert_select "form[action=?] button[aria-label=?]", toggle_read_notification_path(read), "Mark unread"
  end

  test "toggle_read on someone else's notification is a 404" do
    theirs = Notification.create!(recipient: users(:two), actor: @user, notifiable: @card, action: "added_to_card")

    patch toggle_read_notification_url(theirs), as: :turbo_stream

    assert_response :not_found
    assert_not theirs.reload.read?
  end

  test "Mark all as read also clears every row's unread mark, not just the badge" do
    Notification.create!(recipient: @user, actor: users(:two), notifiable: @card, action: "added_to_card")

    patch read_all_notifications_url, as: :turbo_stream

    # The frame itself stays, or it couldn't be fetched again when the bell next opens.
    assert_match %(<turbo-stream action="update" target="notifications_list">), response.body
    assert_no_match "<turbo-frame", response.body
    assert_no_match %(data-notification-read="false"), response.body
  end

  test "the popover links to the notification settings" do
    get notifications_url
    assert_select "a[href=?]", account_settings_path
  end
  # Trello's "added you to the board": about a board, not a card, so it sits
  # under the board's name and opens the board itself.
  test "an added-to-board notification sits under its board and opens it" do
    board = users(:two).boards.create!(name: "Shared Plans")
    board.board_users.create!(user: @user)
    note = Notification.create!(recipient: @user, actor: users(:two), notifiable: board, action: "added_to_board")

    get notifications_url

    assert_response :success
    assert_select "[data-notification-board]", 1 do
      assert_select "*", text: "Shared Plans"
    end
    assert_match "added you to this board", response.body
    assert_select "a[href=?][data-turbo-frame='_top']", read_notification_path(note)

    get read_notification_url(note)
    assert_redirected_to board_url(board)
    assert note.reload.read?
  end

  test "board notifications don't add queries as they grow" do
    small = count_board_notification_queries(2)
    large = count_board_notification_queries(6)

    assert_equal small, large, "board notifications added a query per row"
  end

  test "a notification whose board was deleted is skipped" do
    board = users(:two).boards.create!(name: "Gone soon")
    Notification.create!(recipient: @user, actor: users(:two), notifiable: board, action: "added_to_board")
    # Gone without callbacks (the board's labels go first, for their FK).
    Label.where(board_id: board.id).delete_all
    Board.where(id: board.id).delete_all

    get notifications_url
    assert_response :success
    assert_no_match "added you to this board", response.body
  end
end
