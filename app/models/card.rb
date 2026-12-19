class Card < ApplicationRecord
  include PgSearch::Model

  belongs_to :list
  belongs_to :assignee, class_name: 'User', optional: true

  # NEW: Allow multiple members
  has_many :card_members, dependent: :destroy
  has_many :members, through: :card_members, source: :user

  # Watching: receive this card's notifications without being a member.
  has_many :card_watchers, dependent: :destroy
  has_many :watchers, through: :card_watchers, source: :user

  has_many :comments, dependent: :destroy
  has_many :activities, dependent: :destroy
  has_many :checklists, -> { order(position: :asc) }, dependent: :destroy

  # Polymorphic, so unlike recipient_id/actor_id this can't be backed by a real
  # foreign key — nothing at the DB level stops a destroyed card from leaving its
  # notifications behind. Without this cascade an orphan's `notification.card` is
  # nil, which used to take the whole bell dropdown down (see
  # notifications/_notification, which is now also defensive about it).
  has_many :notifications, as: :notifiable, dependent: :destroy

  # :cover is a named variant. NOT preprocessed — on Cloudinary it's only
  # a fallback (see CardsHelper#card_cover_url / MediaHelper#media_transform_url,
  # which builds Cloudinary's own transformation URL instead), and
  # preprocessing would just enqueue the exact background processing that
  # path exists to avoid.
  has_many_attached :attachments do |attachable|
    attachable.variant :cover, resize_to_fill: [560, 200]
    attachable.variant :thumb, resize_to_limit: [112, 80]
  end

  # NEW: labels
  # CardLabel is a bare join row (no callbacks, no dependents of its own),
  # so a bulk DELETE is safe and avoids one query per row on card destroy.
  has_many :card_labels, dependent: :delete_all
  has_many :labels, through: :card_labels

  # 1. Scope: This ensures that if I move a card to position 1,
  #    it only affects cards in the SAME list, not every card in the database.
  acts_as_list scope: :list

  validates :title, presence: true

  # Only meaningful when BOTH dates are set — either one alone is fine, and so
  # is neither. Deliberately rejects rather than reordering: silently swapping
  # the two would hide a typo instead of surfacing it.
  validate :start_date_not_after_due_date

  # Multi-field search across title, description, AND associated comments.
  # Two strategies combined:
  #
  #   :tsearch  — Postgres full-text search. Stems words ("running" finds
  #               "ran"), ignores stop words, weights matches by field.
  #               Title is weighted A (highest), description B, comments C.
  #
  #   :trigram  — Fuzzy/typo tolerance. Catches misspellings tsearch misses.
  #
  # PgSearch combines both rankings, so an exact-but-stemmed title match
  # outranks a fuzzy comment match — which is what you want.
  pg_search_scope :search_for,
                  against: {
                    title:       'A',
                    description: 'B'
                  },
                  associated_against: {
                    comments: { content: 'C' }
                  },
                  using: {
                    tsearch: {
                      prefix:     true,        # "wet" matches "wetland"
                      dictionary: "english"
                    },
                    trigram: {
                      threshold: 0.2,
                      only:      [:title, :description]  # skip fuzzy on comments — too noisy
                    }
                  }

  # Trello-style soft delete. Archived cards stay in the DB but
  # are hidden from the board view by default.
  scope :active,   -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  scope :with_location, -> {
    where.not(latitude: nil, longitude: nil)
  }

  # Cards whose reminder is due to fire: approaching (within the window), not
  # done, not archived, and not already reminded for this due date.
  # Trello's "Set due date reminder" options, in minutes before the due date.
  # nil = the default (1 day before, what every card got before there was a
  # choice); -1 = None; 0 = at the due time.
  DUE_REMINDER_OPTIONS = {
    -1 => "None", 0 => "At time of due date", 5 => "5 minutes before",
    10 => "10 minutes before", 15 => "15 minutes before", 60 => "1 hour before",
    120 => "2 hours before", 1440 => "1 day before", 2880 => "2 days before"
  }.freeze
  DEFAULT_DUE_REMINDER = 1440

  validates :due_reminder_minutes, inclusion: { in: DUE_REMINDER_OPTIONS.keys }, allow_nil: true

  # Due within the card's reminder window and not yet reminded. The scan runs
  # every 5 minutes (config/recurring.yml), so each window is caught on time.
  # "At time of due date" also catches cards that fell due within the last
  # hour, so a delayed or skipped run doesn't lose them.
  scope :due_reminder_pending, -> {
    now = Time.current
    window = "COALESCE(cards.due_reminder_minutes, #{DEFAULT_DUE_REMINDER}) * INTERVAL '1 minute'"
    # Not on an archived list either: those cards are off the board.
    active.where(completed: false, due_reminder_sent_at: nil)
          .where(list_id: List.active.select(:id))
          .where("cards.due_reminder_minutes IS DISTINCT FROM -1")
          .where(
            "(cards.due_date >= :now AND cards.due_date <= CAST(:now AS timestamp) + #{window}) OR " \
            "(cards.due_reminder_minutes = 0 AND cards.due_date >= :hour_ago AND cards.due_date < :now)",
            now: now, hour_ago: now - 1.hour
          )
  }

  # When the due date changes, the card becomes eligible for a fresh reminder.
  # update_column (used by the scan to stamp sent_at) skips callbacks, so this
  # never fights the scan.
  before_save :clear_due_reminder, if: -> { will_save_change_to_due_date? || will_save_change_to_due_reminder_minutes? }
  def clear_due_reminder
    self.due_reminder_sent_at = nil
  end

  # Association tree the cards/_card partial needs to render without an
  # N+1: labels, members, checklist items, and attachment blobs (for the
  # cover image / attachment count). Shared by every place that re-renders
  # potentially many cards at once — boards#show, lists#move, and the
  # labels turbo-stream broadcasts.
  BOARD_PAGE_INCLUDES = [
    :labels,
    { members: { avatar_attachment: :blob } },
    { checklists: :checklist_items },
    { attachments_attachments: :blob }
  ].freeze

  scope :with_board_page_includes, -> { includes(BOARD_PAGE_INCLUDES) }

  def location?
    latitude.present? && longitude.present?
  end

  # Everyone who should hear about this card: its members, anyone watching the
  # CARD, and anyone watching the card's BOARD. THE audience for card-level
  # notification triggers — `comment` (see Comment's after_create_commit),
  # `due_soon` (DueSoonScanJob), `moved`, `archived`, and `attachment_added`
  # (CardsController/AttachmentsController) all fan out over this rather than
  # over `members`. Board watching widens this method ONCE rather than each of
  # those five call sites needing its own board-watcher lookup.
  #
  # FIREWALL WARNING, said plainly because it's easy to miss when reading any
  # ONE of the five triggers in isolation: a board watcher gets notified about
  # EVERY comment, move, archive, and attachment across EVERY card on that
  # board. That's a firehose by design — it's what opting in to board-level
  # watching means, and it's Trello's own behaviour — but it's a real property
  # of a busy board, not a bug, so don't be surprised by the notification
  # volume a single board watch can generate.
  #
  # Deliberately NOT the audience for `added_to_card` (that one is about the
  # person being added), `removed_from_card` (about the person removed), or
  # `mention` (a mention reaches you whether or not you're a member, a card
  # watcher, or a board watcher).
  #
  # Deduped, so being a member, a card watcher, AND a board watcher all at once
  # still means exactly one notification. `|` on the loaded arrays rather than a
  # UNION query: `members`/`watchers` are already preloaded everywhere this is
  # called from in a loop (DueSoonScanJob includes both plus the board-watcher
  # path — see its own comment), and a scope here would issue a query per card
  # in the scan. `list.board.watchers` is NOT preloadable the same way through a
  # plain `.to_a` call — see DueSoonScanJob's `includes` for how that path stays
  # flat instead.
  def subscribers
    members.to_a | watchers.to_a | list.watchers.to_a | list.board.watchers.to_a
  end

  # Mirrors Board#favorited_by? — same shape for the same kind of thing (a
  # per-user toggle's current state, read by the toggle's own partial). `exists?`
  # costs one query per render, which is fine for the single card the modal shows;
  # it is NOT how the due-soon scan reads watchers (that preloads, see
  # DueSoonScanJob).
  def watched_by?(user)
    return false unless user
    card_watchers.exists?(user_id: user.id)
  end

  def archived?
    archived_at.present?
  end

  def archive!
    update!(archived_at: Time.current)
  end

  def unarchive!
    update!(archived_at: nil)
  end

  def to_param
    "#{id}-#{title.parameterize}"
  end

  def log_activity(user, action, description = nil)
    activities.create(user: user, action: action, description: description)
  end

  # Duplicates this card's content (not its history) into `list`. Copies
  # labels/members as brand new join rows (never touching the source's own
  # card_labels/card_members), checklists+items (each item's completed reset
  # to false — the dominant use of copy-card is "run this task again," so a
  # fresh checklist is the useful default), and attachments.
  #
  # Attachments are copied by attaching the SAME blobs (attach(blob), not
  # attach(io:...)) — a new ActiveStorage::Attachment row per file, pointing
  # at the already-uploaded blob. No re-upload, no Cloudinary round-trip.
  # This is safe against the copy (or the original) later deleting one of
  # its attachments: a DB foreign key on active_storage_attachments.blob_id
  # means ActiveStorage::Blob#purge rescues ActiveRecord::InvalidForeignKey
  # and leaves the blob (and its file) alone as long as another attachment
  # row still references it — see AttachmentsControllerTest's shared-blob
  # deletion-safety test, which is what this behavior is pinned by.
  #
  # Deliberately does NOT copy comments or activities (Trello doesn't
  # either — they belong to the original card's own history).
  # completed/archived_at/comments_count/due_reminder_sent_at are reset
  # rather than copied: due_reminder_sent_at especially, since inheriting a
  # non-nil stamp would make the copy look "already reminded" and it would
  # never get a due-soon notification of its own.
  #
  # card_labels/card_members are built directly (mass-assigned via
  # label_ids=/member_ids=) rather than through CardLabelsController /
  # CardMembersController — that's why copying a card with members never
  # sends added_to_card notifications; that trigger lives only in
  # CardMembersController#create, not a model callback.
  #
  # No explicit position is set on the copy or its checklists/items —
  # acts_as_list's create callback appends each to the bottom of its scope,
  # which is exactly "land last in the target list" for the card itself.
  # `log_activity:` — false for BULK copies (list copy, board copy). A 20-card
  # list copy would otherwise write 20 "copied this card from…" rows into the
  # board's activity feed in one click, and a 200-card board copy is far worse.
  # Single-card copy (CardsController#copy) keeps its activity.
  #
  # Consequence, accepted rather than fixed here: a bulk copy leaves NO activity
  # trail at all, because Activity belongs_to :card — there is no list-level or
  # board-level activity row to write instead. That's the already-known
  # "board- and list-level events in the activity feed" gap, not something this
  # introduces.
  #
  # `label_map:` — {source_label_id => new_label_id}, for copying onto a
  # DIFFERENT board. Labels belong_to :board, so the default
  # `copy.label_ids = label_ids` is only correct within one board; on a new board
  # it would attach the SOURCE board's label rows to cards on the copy, which
  # renders the wrong labels and breaks when the source's labels change or are
  # deleted. Board copy builds the map (see Board#copy_to) and passes it; list
  # copy is same-board only and passes nil.
  # keep: Trello's Copy card "Keep" checkboxes. Everything is kept unless a
  # key is passed as false; List#copy_to and Board#copy_to pass nothing.
  def copy_to(list:, title:, user:, log_activity: true, label_map: nil, keep: {})
    keep = { checklists: true, labels: true, members: true }.merge(keep)
    new_title = title.presence || self.title
    copy = nil

    transaction do
      copy = list.cards.create!(
        title: new_title,
        description: description,
        start_date: start_date,
        due_date: due_date,
        due_reminder_minutes: due_reminder_minutes,
        cover_color: cover_color,
        latitude: latitude,
        longitude: longitude,
        location_name: location_name,
        location_address: location_address,
        assignee_id: assignee_id,
        completed: false,
        archived_at: nil,
        due_reminder_sent_at: nil
      )

      # compact: a source label with no entry in the map is dropped rather than
      # carried across as a cross-board reference. Can't happen with a map built
      # from the whole source board, but silently dropping beats silently leaking.
      if keep[:labels]
        copy.label_ids = label_map ? label_ids.filter_map { |id| label_map[id] } : label_ids
      end
      copy.member_ids = member_ids if keep[:members]
      links.each { |link| copy.links.create!(url: link.url, title: link.title, user: link.user) }
      if attachments.attached?
        copy.attachments.attach(attachments.map(&:blob))
        # Same cover on the copy: the copied attachment sharing the cover's blob.
        if cover_removed?
          copy.update_column(:cover_removed, true)
        elsif (cover = cover_image)
          copied_cover = copy.attachments_attachments.reload.find { |att| att.blob_id == cover.blob_id }
          copy.update_column(:cover_attachment_id, copied_cover.id) if copied_cover
        end
      end

      (keep[:checklists] ? checklists : []).each do |checklist|
        copied_checklist = copy.checklists.create!(title: checklist.title)
        checklist.checklist_items.each do |item|
          copied_checklist.checklist_items.create!(content: item.content, completed: false)
        end
      end

      copy.log_activity(user, "copied", self.title) if log_activity
    end

    copy
  end

  # Due-date status helpers — used by views to color the due-date pill.
  # :complete > :overdue > :due_soon > :upcoming > :none
  def due_status
    return :none     if due_date.blank?
    return :complete if completed?
    return :overdue  if due_date < Time.current
    return :due_soon if due_date < 24.hours.from_now
    :upcoming
  end

  def overdue?
    due_status == :overdue
  end

  # True only when the card spans real calendar time. Everything date-range
  # (the Planner's bars) hangs off this, which is what makes a nil start_date
  # behave exactly as before: no range, so a single point on the due date.
  def date_range?
    start_date.present? && due_date.present?
  end

  # Every calendar day this card occupies on the Planner, in order. A range
  # covers start..due inclusive; anything else is just the due day, which is
  # the pre-start_date behaviour. Returns [] for an undated card.
  def planner_days
    return [] if due_date.blank?
    return [due_date.to_date] unless date_range?

    (start_date.to_date..due_date.to_date).to_a
  end

  # The days a range card should occupy in the SIDE PANEL agenda: at most its
  # start day, today, and its due day.
  #
  # The calendar grid still uses planner_days and still draws a bar on every
  # spanned day — only the agenda collapses. The agenda's window is 22 days
  # (today..today+21), so a card spanning a quarter previously took every single
  # row and crowded everything else out. Start / today / due are the three facts
  # a viewer actually needs from a long card: when it began, that it's live right
  # now, and when it lands.
  #
  # Non-ranges are untouched — a due-only card, or a start==due point, falls
  # straight through to planner_days and yields its single day, exactly as before.
  # The caller still clips these to the visible window, so a start before it or a
  # due after it simply drops out (see PlannerController#panel).
  def agenda_days(today: Date.current)
    return planner_days unless date_range?

    first_day = start_date.to_date
    last_day  = due_date.to_date
    return planner_days if first_day == last_day

    days = [first_day, last_day]
    days << today if today.between?(first_day, last_day)
    days.uniq.sort
  end

  # The card's cover (Trello). Make cover pins an image (cover_attachment_id);
  # Remove cover means none (cover_removed); otherwise the first image is the
  # cover, as it always was. Resolved in Ruby against the (board-page
  # eager-loaded) attachments, so no query per tile. A pinned attachment that
  # has since been deleted falls back to the first image.
  def cover_image
    # A colour cover (Trello) replaces the image one.
    return nil if cover_color.present? || cover_removed? || !attachments.attached?

    images = attachments.select(&:image?)
    images.find { |att| att.id == cover_attachment_id } || images.first
  end

  # Trello: after Remove cover, the next image uploaded becomes the cover.
  # Called by CardAttachmentService with the attachments it just added.
  # Trello's link attachments (CardLink); links_count is their counter cache.
  has_many :links, -> { order(:created_at) }, class_name: "CardLink", dependent: :destroy

  validates :cover_color, inclusion: { in: Label::COLORS }, allow_nil: true

  def adopt_cover_from!(new_attachments)
    return unless cover_removed?

    image = new_attachments.find(&:image?)
    update_columns(cover_attachment_id: image.id, cover_removed: false) if image
  end

  private

  def start_date_not_after_due_date
    return if start_date.blank? || due_date.blank?
    return if start_date <= due_date

    errors.add(:start_date, "must be on or before the due date")
  end
end
