class User < ApplicationRecord
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable

  before_destroy :take_every_turn # before the associations below, so before anything goes

  # Settings offers Deactivate (#deactivate!), which keeps the account, and "Cancel my
  # account", which deletes it. What it wrote on other people's boards is history, so
  # that's nullified and shown as "Deleted User", not destroyed. (The notifications
  # other people got from it too, by the database.)
  has_many :boards,        dependent: :destroy   # boards die with their owner — keep :destroy
  has_many :board_users,   dependent: :destroy   # membership is current state, not history
  has_many :card_members,  dependent: :destroy   # same — current state
  has_many :comments,      dependent: :nullify   # historical — preserve the comment text
  has_many :activities,    dependent: :nullify   # historical — preserve the audit trail
  has_many :board_favorites, dependent: :destroy
  has_many :card_watchers,   dependent: :destroy   # current state, like card_members
  has_many :board_watchers,  dependent: :destroy   # current state, like card_watchers
  has_many :list_watchers,   dependent: :destroy   # same, for Trello's list Watch
  has_many :card_links,      dependent: :nullify   # links they attached stay on the card
  has_many :comment_reactions, dependent: :destroy
  has_many :notifications, foreign_key: :recipient_id, dependent: :destroy
  has_many :board_invite_sends, foreign_key: :sender_id, dependent: :delete_all # the invite limit's log
  has_many :join_requests # boards they've asked to join (see before_destroy below)
  has_many :join_request_attempts # that limit's log (the database deletes these)

  # After the associations above, so last. What told admins they'd asked to join names
  # them, which would stop the account being deleted. The lock waits for a request
  # that's just being made, and holds up any other.
  before_destroy do
    lock!
    withdraw_join_requests
  end

  has_many :shared_boards,    through: :board_users, source: :board
  has_many :favorited_boards, through: :board_favorites, source: :board
  has_many :assigned_cards,   through: :card_members, source: :card
  has_many :watched_cards,    through: :card_watchers, source: :card
  has_many :watched_boards,   through: :board_watchers, source: :board

  # :chip is 2x a h-8 chip (comment/activity/nav rows); :thumb is for the
  # h-16 profile identity block. NOT preprocessed — on Cloudinary these
  # named variants are only a fallback (see AvatarsHelper#avatar_image_url,
  # which builds Cloudinary's own transformation URLs instead), and
  # preprocessing would just enqueue the exact background processing that
  # path exists to avoid.
  has_one_attached :avatar do |attachable|
    attachable.variant :chip, resize_to_fill: [64, 64]
    attachable.variant :thumb, resize_to_fill: [160, 160]
  end

  # ---- Appearance ----
  #
  # The value is written into <html data-theme="..."> (see ApplicationHelper),
  # where CSS keys the whole dark palette off it. Light and dark only — a
  # "Match system"/prefers-color-scheme option used to exist here and was
  # removed by design (see the git history if you're looking for it).
  #
  # Unscoped (no `on:` context) on purpose, unlike the name validation below:
  # the theme switcher saves through a plain `update`, and an unvalidated column
  # feeding straight into an HTML attribute is how you get an injected attribute
  # value. The allowlist IS the sanitiser.
  THEMES = %w[light dark].freeze

  validates :theme, inclusion: { in: THEMES }

  # Only enforced on the Account > Profile name form (AccountController
  # passes context: :profile_update). Can't use `validates :name,
  # presence: true` unscoped — that would call the #name reader below,
  # which already falls back to the email prefix and so is NEVER blank,
  # making a plain presence validation a silent no-op. Checking the raw
  # attribute directly via a custom validation is what actually catches
  # a blank submission, and scoping it to :profile_update keeps every
  # other save path (deactivate!, Devise's own updates, fixtures) — none
  # of which ever set a name — from suddenly failing validation.
  validate :name_fits_for_profile_update, on: :profile_update

  NAME_LIMIT = 100

  # Deliberately NOT scoped to :profile_update (or any context) — avatar
  # upload is its own action using a plain save (see AccountController),
  # specifically so it never rides the name-presence check above. Scoped
  # to attachment_changes so an unrelated save (deactivate!, Devise) never
  # re-validates an already-valid, already-attached avatar.
  validate :avatar_must_be_valid, if: -> { attachment_changes["avatar"].present? }

  # ---- Shared demo logins ----

  # The people in db/seeds.rb, whose password is public
  # (see ApplicationController#protect_demo_account).
  DEMO_EMAILS = %w[demo ada grace alan katherine].map { |name| "#{name}@example.com" }.freeze

  def demo?
    DEMO_EMAILS.include?(email)
  end

  # ---- Soft delete ----

  scope :active,      -> { where(deactivated_at: nil) }
  scope :deactivated, -> { where.not(deactivated_at: nil) }

  def deactivated?
    deactivated_at.present?
  end

  def deactivate!
    transaction do
      take_every_turn
      update!(deactivated_at: Time.current)
      # Strip them from active assignments but keep their comments/activities intact.
      board_users.order(:board_id).each(&:destroy!)
      card_members.destroy_all
      # Watching is an active subscription, not history — same category as
      # card_members. Without this a deactivated user keeps accruing comment and
      # due_soon notifications for every card they were watching.
      card_watchers.destroy_all
      # Same reasoning, board-level: without this a deactivated account keeps
      # accruing notifications for every board it watched.
      board_watchers.destroy_all
      list_watchers.destroy_all
    end
    # Nobody can add them now. Only once that's saved: a request being made at the
    # same moment is then either here to be found, or finds the account closed
    # (Board#ask_to_join).
    withdraw_join_requests
  end

  def reactivate!
    update!(deactivated_at: nil)
  end

  # Override Devise so deactivated users can't log in.
  def active_for_authentication?
    super && !deactivated?
  end

  def inactive_message
    deactivated? ? :deactivated : super
  end

  # ---- existing methods ----

  def all_boards
    Board.where(user_id: id).or(Board.where(id: board_users.select(:board_id)))
  end

  # Trello's Admin role: the boards they created, or were made an admin of.
  def admin_boards
    Board.where(user_id: id).or(Board.where(id: board_users.where(admin: true).select(:board_id)))
  end

  # The boards whose people they can add and remove (Share): an admin always, a
  # member unless that's been limited to admins.
  def boards_to_share
    admin_boards.or(Board.where(id: board_users.select(:board_id), members_manage_people: true))
  end

  def all_lists
    List.where(board_id: all_boards.select(:id))
  end

  def all_cards
    Card.where(list_id: all_lists.select(:id))
  end

  # ---- Listing scopes: the all_* scopes above, minus closed boards ----
  #
  # The all_* scopes back AUTHORIZATION (set_board, board_scoped_list,
  # every `find(params[...])` in the app) and must keep resolving a closed
  # board — otherwise its owner could never reach the page that reopens it.
  # These open_* scopes are the LISTING counterparts: use them anywhere boards
  # or their cards are enumerated or aggregated rather than looked up by id.
  # Two names instead of one flag is deliberate — it makes "did this call site
  # get the closed-board filter?" a grep, not a code read.
  def open_boards
    all_boards.merge(Board.open)
  end

  # Archived lists (Trello) drop out of listings too — their cards stay out
  # of search, the planner and the account Cards page — while all_lists keeps
  # them findable for restoring and for direct card links.
  def open_lists
    List.active.where(board_id: open_boards.select(:id))
  end

  def open_cards
    Card.where(list_id: open_lists.select(:id))
  end

  def all_checklists
    Checklist.where(card_id: all_cards.select(:id))
  end

  def all_checklist_items
    ChecklistItem.where(checklist_id: all_checklists.select(:id))
  end

  # Never longer than the limit, which names saved before there was one, and email
  # addresses, can be.
  def name
    own = self[:name].presence if has_attribute?(:name)
    (own || email.split('@').first.capitalize).truncate(NAME_LIMIT)
  end

  def display_name
    deactivated? ? "#{name} (deactivated)" : name
  end

  def initials
    name.split.map(&:first).join.upcase.first(2)
  end

  # Opt-out: unknown / unset types default to on. Stored values are real JSON
  # booleans (see AccountController#update_settings).
  def notifies?(action)
    notification_preferences.fetch(action.to_s, true)
  end

  private

  # Before the account is closed or deleted: a turn on every board whose people, or
  # who's asking to join them, that changes.
  def take_every_turn
    Board.take_turns(all_boards.pluck(:id) | join_requests.pluck(:board_id))
  end

  def withdraw_join_requests
    join_requests.includes(:board).each { |join_request| join_request.board.finish_join_request(self) }
  end

  def name_fits_for_profile_update
    errors.add(:name, "can't be blank") if self[:name].blank?
    errors.add(:name, :too_long, count: NAME_LIMIT) if self[:name].to_s.length > NAME_LIMIT
  end

  ALLOWED_AVATAR_TYPES = %w[image/png image/jpeg image/webp].freeze

  def avatar_must_be_valid
    return unless avatar.attached?

    unless avatar.blob.content_type.in?(ALLOWED_AVATAR_TYPES)
      errors.add(:avatar, "must be a PNG, JPEG, or WebP")
    end

    if avatar.blob.byte_size > 5.megabytes
      errors.add(:avatar, "must be smaller than 5 MB")
    end
  end
end
