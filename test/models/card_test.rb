require "test_helper"

class CardTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include ActionDispatch::TestProcess::FixtureFile

  # Attaching files can enqueue Active Storage jobs (analysis) — under
  # this app's default :async adapter those can run on a background
  # thread that races transactional fixtures. See CardsControllerTest /
  # NotificationTest for the same gotcha.
  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
  end

  teardown do
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  # :cover is intentionally NOT preprocessed (see Card's has_many_attached
  # block) — preprocessing enqueues an ActiveStorage::TransformJob that,
  # on this app's Cloudinary storage, round-trips the original and fails
  # ActiveStorage::IntegrityError (see MediaHelper#media_transform_url,
  # which builds Cloudinary's own transformation URL instead and never
  # needs this job to have run).
  test "attaching a cover-eligible image does not enqueue a preprocessing TransformJob" do
    card = cards(:one)
    file = { io: File.open(Rails.root.join("test/fixtures/files/test.png")), filename: "test.png", content_type: "image/png" }

    assert_no_enqueued_jobs(only: ActiveStorage::TransformJob) do
      card.attachments.attach(file)
    end
  end

  # --- due_reminder_pending ---

  test "due_reminder_pending includes a card due within the window with a member" do
    card = cards(:one)
    card.update!(due_date: 12.hours.from_now)

    assert_includes Card.due_reminder_pending, card
  end

  test "due_reminder_pending excludes a completed card" do
    card = cards(:one)
    card.update!(due_date: 12.hours.from_now, completed: true)

    assert_not_includes Card.due_reminder_pending, card
  end

  test "due_reminder_pending excludes an archived card" do
    card = cards(:one)
    card.update!(due_date: 12.hours.from_now, archived_at: Time.current)

    assert_not_includes Card.due_reminder_pending, card
  end

  test "due_reminder_pending excludes a card already stamped for its current due date" do
    card = cards(:one)
    card.update!(due_date: 12.hours.from_now)
    card.update_column(:due_reminder_sent_at, Time.current)

    assert_not_includes Card.due_reminder_pending, card
  end

  test "due_reminder_pending excludes a card due outside the window" do
    card = cards(:one)
    card.update!(due_date: 48.hours.from_now)

    assert_not_includes Card.due_reminder_pending, card
  end

  test "due_reminder_pending excludes a card with no due date" do
    card = cards(:one)
    card.update!(due_date: nil)

    assert_not_includes Card.due_reminder_pending, card
  end

  test "due_reminder_pending excludes a card that is already overdue" do
    card = cards(:one)
    card.update!(due_date: 1.hour.ago)

    assert_not_includes Card.due_reminder_pending, card
  end

  # --- per-card reminder (Trello's "Set due date reminder") ---

  test "a 2-days-before reminder picks up a card due in 36 hours" do
    card = cards(:one)
    card.update!(due_date: 36.hours.from_now, due_reminder_minutes: 2880)
    assert_includes Card.due_reminder_pending, card
  end

  test "a 5-minutes-before reminder waits for a card due in an hour" do
    card = cards(:one)
    card.update!(due_date: 1.hour.from_now, due_reminder_minutes: 5)
    assert_not_includes Card.due_reminder_pending, card
  end

  test "reminder None never reminds" do
    card = cards(:one)
    card.update!(due_date: 1.hour.from_now, due_reminder_minutes: -1)
    assert_not_includes Card.due_reminder_pending, card
  end

  test "an at-due-time reminder catches a card that fell due since the last scan" do
    card = cards(:one)
    card.update!(due_date: 3.minutes.ago, due_reminder_minutes: 0)
    assert_includes Card.due_reminder_pending, card
  end

  # Review finding: with an hourly scan and a [now, now + reminder] window, a
  # 5-minute reminder was only sent if the card fell due within 5 minutes of a
  # scan. The reminder is due once its time has come, and the scan runs often
  # enough (config/recurring.yml) to send it on time.
  test "a 5-minutes-before reminder is pending once its time has come" do
    card = cards(:one)
    card.update!(due_date: 3.minutes.from_now, due_reminder_minutes: 5)
    assert_includes Card.due_reminder_pending, card
  end

  test "a reminder whose card fell due a while ago is not sent late" do
    card = cards(:one)
    card.update!(due_date: 30.minutes.ago, due_reminder_minutes: 5)
    assert_not_includes Card.due_reminder_pending, card
  end

  # Review finding: archiving a list takes its cards off the board, so they
  # shouldn't keep sending reminders.
  test "a card in an archived list gets no due reminder" do
    card = cards(:one)
    card.update!(due_date: 2.hours.from_now)
    card.list.archive!
    assert_not_includes Card.due_reminder_pending, card
  end

  test "the due-soon scan runs often enough for the shortest reminder" do
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "due_soon_scan", "schedule")
    assert_equal "every 5 minutes", schedule
  end

  test "changing the reminder makes the card eligible again" do
    card = cards(:one)
    card.update!(due_date: 1.hour.from_now)
    card.update_column(:due_reminder_sent_at, Time.current)
    card.update!(due_reminder_minutes: 2880)
    assert_nil card.reload.due_reminder_sent_at
  end

  test "due_reminder_minutes only accepts Trello's options" do
    card = cards(:one)
    card.due_reminder_minutes = 7
    assert_not card.valid?
  end

  # --- copy keeps what the card shows ---

  test "a copy keeps the start date, the due reminder and a colour cover" do
    card = cards(:one)
    card.update!(start_date: 1.day.from_now.to_date, due_date: 3.days.from_now,
                 due_reminder_minutes: 120, cover_color: "purple")

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal card.start_date, copy.start_date
    assert_equal 120, copy.due_reminder_minutes
    assert_equal "purple", copy.cover_color
  end

  # --- reset-on-due-date-change ---

  test "changing a card's due date clears an existing due_reminder_sent_at" do
    card = cards(:one)
    card.update!(due_date: 12.hours.from_now)
    card.update_column(:due_reminder_sent_at, Time.current)

    card.update!(due_date: 6.hours.from_now)

    assert_nil card.reload.due_reminder_sent_at
  end

  test "saving a card without changing due_date leaves due_reminder_sent_at intact" do
    card = cards(:one)
    card.update!(due_date: 12.hours.from_now)
    sent_at = Time.current
    card.update_column(:due_reminder_sent_at, sent_at)

    card.update!(title: "Renamed")

    assert_in_delta sent_at, card.reload.due_reminder_sent_at, 1.second
  end

  # --- #copy_to ---

  test "copy_to copies description" do
    card = cards(:one)
    card.update!(description: "Original description")

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal "Original description", copy.description
  end

  test "copy_to copies labels and members as new join rows, leaving the source's untouched" do
    card = cards(:one)
    card.labels << labels(:two)
    card.members << users(:two)

    original_card_label_ids = card.card_labels.pluck(:id)
    original_card_member_ids = card.card_members.pluck(:id)

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal card.labels.map(&:id).sort, copy.labels.map(&:id).sort
    assert_equal card.members.map(&:id).sort, copy.members.map(&:id).sort

    # The source's own join rows must be untouched (not moved/stolen) —
    # the copy must own brand new card_labels/card_members rows.
    assert_equal original_card_label_ids.sort, card.reload.card_labels.pluck(:id).sort
    assert_equal original_card_member_ids.sort, card.reload.card_members.pluck(:id).sort
    assert_empty copy.card_labels.pluck(:id) & original_card_label_ids
    assert_empty copy.card_members.pluck(:id) & original_card_member_ids
  end

  test "copy_to copies checklists and items, resetting each item's completed to false" do
    card = cards(:one)
    checklist = checklists(:one)
    checklist.checklist_items.first.update!(completed: true)
    second_item = checklist.checklist_items.create!(content: "Second item", completed: true, position: 2)

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal 1, copy.checklists.count
    copied_checklist = copy.checklists.first
    assert_equal checklist.title, copied_checklist.title
    assert_equal 2, copied_checklist.checklist_items.count
    assert copied_checklist.checklist_items.all? { |item| item.completed == false }
    assert_equal [checklist_items(:one).content, second_item.content].sort,
                 copied_checklist.checklist_items.map(&:content).sort
  end

  test "copy_to does not copy comments or activities" do
    card = cards(:one)
    card.comments.create!(user: users(:one), content: "A comment")
    card.log_activity(users(:one), "renamed", "Something")

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal 0, copy.comments.count
    assert_equal 1, copy.activities.count
    assert_equal "copied", copy.activities.first.action
  end

  test "copy_to resets completed, archived_at, comments_count, and due_reminder_sent_at even when the source's are set" do
    card = cards(:one)
    card.update_column(:completed, true)
    card.update_column(:archived_at, Time.current)
    card.update_column(:comments_count, 5)
    card.update_column(:due_reminder_sent_at, Time.current)

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal false, copy.completed
    assert_nil copy.archived_at
    assert_equal 0, copy.comments_count
    assert_nil copy.due_reminder_sent_at
  end

  test "copy_to copies due_date and location fields" do
    card = cards(:one)
    due = 2.days.from_now
    card.update!(due_date: due, latitude: 40.7128, longitude: -74.0060, location_name: "NYC", location_address: "New York, NY")

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_in_delta due, copy.due_date, 1.second
    assert_equal 40.7128, copy.latitude.to_f
    assert_equal(-74.0060, copy.longitude.to_f)
    assert_equal "NYC", copy.location_name
    assert_equal "New York, NY", copy.location_address
  end

  test "copy_to lands the copy last in the target list" do
    card = cards(:one)
    existing = card.list.cards.create!(title: "Existing bottom card")

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert copy.position > existing.reload.position
  end

  test "copy_to into a different list works" do
    card = cards(:one)
    target = card.list.board.lists.create!(name: "Different List")

    copy = card.copy_to(list: target, title: "Copy", user: users(:one))

    assert_equal target.id, copy.list_id
    assert_not_equal card.list_id, copy.list_id
  end

  test "copy_to into the same list works" do
    card = cards(:one)

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal card.list_id, copy.list_id
  end

  test "copy_to uses the submitted title when present" do
    card = cards(:one)

    copy = card.copy_to(list: card.list, title: "Custom Title", user: users(:one))

    assert_equal "Custom Title", copy.title
  end

  test "copy_to falls back to the source title when the submitted title is blank" do
    card = cards(:one)
    card.update!(title: "Source Title")

    copy = card.copy_to(list: card.list, title: "", user: users(:one))

    assert_equal "Source Title", copy.title
  end

  # --- #copy_to attachments (copy-card-polish) ---

  test "copy_to copies attachments by reusing the existing blobs, not re-uploading" do
    card = cards(:one)
    card.attachments.attach(fixture_file_upload("test.png", "image/png"))

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal card.attachments.count, copy.attachments.count
    assert_equal card.attachments.first.blob_id, copy.attachments.first.blob_id
  end

  test "copy_to's cover_image resolves when the source has an image attachment" do
    card = cards(:one)
    card.attachments.attach(fixture_file_upload("test.png", "image/png"))

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert copy.cover_image.present?
    assert_equal card.cover_image.blob_id, copy.cover_image.blob_id
  end

  test "copy_to works fine for a card with no attachments" do
    card = cards(:one)
    assert_not card.attachments.attached?

    copy = card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_not copy.attachments.attached?
    assert_nil copy.cover_image
  end

  test "copy_to does not modify the source card's attachments" do
    card = cards(:one)
    card.attachments.attach(fixture_file_upload("test.png", "image/png"))
    original_count = card.attachments.count

    card.copy_to(list: card.list, title: "Copy", user: users(:one))

    assert_equal original_count, card.reload.attachments.count
  end

  # Card#copy_to attaches blobs at the model level (attach(blob), never through
  # AttachmentsController or CardsController#update), so the controller-level
  # attachment_added trigger simply never fires here — no guard was added to
  # copy_to for this, and none should be needed. Asserting it so the absence is
  # deliberate, not an untested gap: a five-attachment card must not spam every
  # subscriber on a bulk copy.
  test "copy_to notifies nobody even when the source card has subscribers and attachments" do
    card = cards(:one)
    card.attachments.attach(fixture_file_upload("test.png", "image/png"), fixture_file_upload("test.txt", "text/plain"))
    member = User.create!(email: "copy-sub-member@example.com", password: "password")
    watcher = User.create!(email: "copy-sub-watcher@example.com", password: "password")
    card.list.board.board_users.create!(user: member)
    card.list.board.board_users.create!(user: watcher)
    card.members << member
    CardWatcher.create!(card: card, user: watcher)

    assert_no_difference "Notification.count" do
      card.copy_to(list: card.list, title: "Copy", user: users(:one))
    end
  end

  # --- start_date / due_date range validation ---

  test "start_date on or before due_date is valid" do
    card = cards(:one)
    card.due_date   = 5.days.from_now
    card.start_date = 2.days.from_now
    assert card.valid?

    card.start_date = card.due_date
    assert card.valid?, "same instant should be allowed (start <= due)"
  end

  test "start_date after due_date is rejected and never silently swapped" do
    card = cards(:one)
    card.due_date   = 2.days.from_now
    card.start_date = 5.days.from_now

    assert_not card.valid?
    assert_includes card.errors[:start_date].join, "on or before the due date"

    # The values stay exactly as submitted — no reordering behind the user's back.
    assert_operator card.start_date, :>, card.due_date
  end

  test "start_date alone is allowed" do
    card = cards(:one)
    card.update!(due_date: nil, start_date: 3.days.from_now)
    assert_nil card.reload.due_date
    assert_not_nil card.start_date
  end

  test "due_date alone is allowed" do
    card = cards(:one)
    card.update!(start_date: nil, due_date: 3.days.from_now)
    assert_nil card.reload.start_date
    assert_not_nil card.due_date
  end

  test "both dates nil is allowed" do
    card = cards(:one)
    card.update!(start_date: nil, due_date: nil)
    assert card.reload.valid?
  end

  test "date_range? is true only when both dates are present" do
    card = cards(:one)

    card.assign_attributes(start_date: nil, due_date: nil)
    assert_not card.date_range?

    card.assign_attributes(start_date: 1.day.from_now, due_date: nil)
    assert_not card.date_range?

    card.assign_attributes(start_date: nil, due_date: 1.day.from_now)
    assert_not card.date_range?

    card.assign_attributes(start_date: 1.day.from_now, due_date: 2.days.from_now)
    assert card.date_range?
  end

  test "planner_days covers every day from start to due, inclusive" do
    card = cards(:one)
    card.assign_attributes(start_date: Time.zone.parse("2026-05-04 09:00"), due_date: Time.zone.parse("2026-05-06 17:00"))

    assert_equal [Date.new(2026, 5, 4), Date.new(2026, 5, 5), Date.new(2026, 5, 6)], card.planner_days
  end

  test "planner_days is just the due date when there is no start date" do
    card = cards(:one)
    card.assign_attributes(start_date: nil, due_date: Time.zone.parse("2026-05-06 17:00"))

    assert_equal [Date.new(2026, 5, 6)], card.planner_days
  end

  # --- #copy_to graceful failure ---

  # --- #subscribers: the audience for card-level notification triggers ---

  # cards(:one) arrives with card_members(:one) already attached, so these build
  # a fresh card to start from a genuinely empty audience.
  def bare_card
    lists(:one).cards.create!(title: "Subscribers fixture")
  end

  test "subscribers is empty when a card has neither members nor watchers" do
    assert_empty bare_card.subscribers
  end

  test "subscribers includes members" do
    card = bare_card
    card.members << users(:one)

    assert_equal [users(:one)], card.reload.subscribers
  end

  test "subscribers includes watchers who are not members" do
    card = bare_card
    watcher = User.create!(email: "sub-watcher@example.com", password: "password")
    CardWatcher.create!(card: card, user: watcher)

    assert_equal [watcher], card.reload.subscribers
    assert_not_includes card.members, watcher, "a watcher must not become a member"
  end

  test "subscribers unions members and watchers" do
    card = bare_card
    member = users(:one)
    watcher = User.create!(email: "sub-union@example.com", password: "password")
    card.members << member
    CardWatcher.create!(card: card, user: watcher)

    assert_equal [member, watcher].sort_by(&:id), card.reload.subscribers.sort_by(&:id)
  end

  test "subscribers dedupes someone who is both a member and a watcher" do
    card = bare_card
    both = users(:one)
    card.members << both
    CardWatcher.create!(card: card, user: both)

    assert_equal [both], card.reload.subscribers
    assert_equal 1, card.subscribers.count(both), "must appear exactly once"
  end

  # --- board watching widens subscribers too ---

  test "subscribers includes a board watcher who is neither a card member nor a card watcher" do
    card = bare_card
    board_watcher = User.create!(email: "sub-board-watcher@example.com", password: "password")
    BoardWatcher.create!(board: card.list.board, user: board_watcher)

    assert_equal [board_watcher], card.reload.subscribers
    assert_not_includes card.members, board_watcher
    assert_not_includes card.watchers, board_watcher
  end

  test "subscribers unions members, card watchers, and board watchers" do
    card = bare_card
    member = users(:one)
    card_watcher = User.create!(email: "sub-triple-card@example.com", password: "password")
    board_watcher = User.create!(email: "sub-triple-board@example.com", password: "password")
    card.members << member
    CardWatcher.create!(card: card, user: card_watcher)
    BoardWatcher.create!(board: card.list.board, user: board_watcher)

    assert_equal [member, card_watcher, board_watcher].sort_by(&:id), card.reload.subscribers.sort_by(&:id)
  end

  test "subscribers dedupes someone who is both a board watcher and a card member" do
    card = bare_card
    both = users(:one)
    card.members << both
    BoardWatcher.create!(board: card.list.board, user: both)

    assert_equal [both], card.reload.subscribers
    assert_equal 1, card.subscribers.count(both), "must appear exactly once"
  end

  test "a board watcher of a DIFFERENT board is not a subscriber" do
    card = bare_card
    other_board_watcher = User.create!(email: "sub-other-board@example.com", password: "password")
    BoardWatcher.create!(board: boards(:two), user: other_board_watcher)

    assert_empty card.reload.subscribers
  end

  test "watched_by? reflects the join row" do
    card = bare_card
    user = users(:one)

    assert_not card.watched_by?(user)
    CardWatcher.create!(card: card, user: user)
    assert card.reload.watched_by?(user)
  end

  test "watched_by? is false for a nil user" do
    assert_not cards(:one).watched_by?(nil)
  end

  test "copy_to raises RecordInvalid (inside its transaction) when the resulting title is blank" do
    card = cards(:one)
    # update_column bypasses the title-presence validation — simulates a
    # source row already in a bad state, since a real persisted card can
    # never have a blank title through normal means (title.presence would
    # otherwise always fall back to a valid source title).
    card.update_column(:title, "")

    assert_no_difference -> { Card.count } do
      assert_raises(ActiveRecord::RecordInvalid) do
        card.copy_to(list: card.list, title: "", user: users(:one))
      end
    end
  end

  # The Dates form shows a nil reminder as its default (1 day before), so
  # saving it turns nil into 1440: the same reminder, not a new one.
  test "saving the default reminder over none stored doesn't send the reminder again" do
    card = cards(:one)
    card.update!(due_date: 10.hours.from_now)
    card.update_columns(due_reminder_minutes: nil, due_reminder_sent_at: 1.hour.ago)

    card.update!(start_date: 1.day.ago, due_reminder_minutes: Card::DEFAULT_DUE_REMINDER)
    assert card.reload.due_reminder_sent_at, "an unchanged reminder was cleared to be sent again"

    card.update!(due_reminder_minutes: 60)
    assert_nil card.reload.due_reminder_sent_at, "a new reminder time still sends"
  end
end
