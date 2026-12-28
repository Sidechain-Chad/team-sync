class Board < ApplicationRecord
  include PgSearch::Model

  belongs_to :user

  # Before the associations below, so before anything goes: someone asking to join
  # part-way through would leave a row that stops the board itself being deleted.
  before_destroy -> { Board.take_turns([id]) }

  # `lists` is the board as you see it: archived lists (Trello archives,
  # never deletes) are left out, so every board render, picker and copy skips
  # them without asking. `archived_lists` feeds the Archived items panel, and
  # `every_list` exists so destroying a board takes archived lists too.
  has_many :lists, -> { where(archived_at: nil).order(position: :asc) }, inverse_of: :board
  has_many :archived_lists, -> { where.not(archived_at: nil).order(archived_at: :desc) }, class_name: "List"
  has_many :every_list, class_name: "List", dependent: :destroy
  has_many :board_users, dependent: :destroy
  has_many :members, through: :board_users, source: :user
  # Trello's invites to emails with no account yet (Share board), and the
  # "added you to this board" notifications that point at the board.
  has_many :invitations, class_name: "BoardInvitation", dependent: :delete_all
  has_many :notifications, as: :notifiable, dependent: :delete_all
  has_many :join_requests, dependent: :delete_all
  has_many :labels, dependent: :destroy
  has_many :board_favorites, dependent: :destroy
  has_many :favorited_by_users, through: :board_favorites, source: :user

  # Watching: receive this board's cards' notifications, and be told when a
  # card is added, without being a member of any specific card. Widens
  # Card#subscribers (members ∪ card watchers ∪ board watchers) for every card
  # on this board — see that method for the audience it does and doesn't reach.
  has_many :board_watchers, dependent: :destroy
  # Board-level events only (card events reach the board through its cards).
  has_many :board_activities, -> { where(card_id: nil) }, class_name: "Activity", dependent: :delete_all
  has_many :watchers, through: :board_watchers, source: :user

  # :tile is a named variant. NOT preprocessed — on Cloudinary it's only a
  # fallback (see boards/_cover.html.erb / MediaHelper#media_transform_url,
  # which builds Cloudinary's own transformation URL instead), and
  # preprocessing would just enqueue the exact background processing that
  # path exists to avoid.
  has_one_attached :avatar do |attachable|
    attachable.variant :tile, resize_to_fill: [400, 160]
  end

  # :canvas/:tile are named variants, NOT preprocessed — on Cloudinary
  # they're only a fallback (see BoardsHelper#board_background_url /
  # MediaHelper#media_transform_url, which builds Cloudinary's own
  # transformation URL instead), and preprocessing would just enqueue the
  # exact background processing that path exists to avoid.
  has_one_attached :background do |attachable|
    attachable.variant :canvas, resize_to_fill: [2000, 1200]  # full-bleed wallpaper
    attachable.variant :tile,   resize_to_fill: [400, 160]    # index-tile crop
  end

  validates :name, presence: true
  # An empty About form sends "", which would read as a change from no
  # description (nil) and log "changed description of this board".
  normalizes :description, with: ->(description) { description.presence }

  # Single-field trigram search on board name. against: :name +
  # ranked_by similarity gives us typo-tolerant matching ranked by
  # how close the match is. Threshold 0.2 is forgiving enough for
  # real typos but filters out spurious 1-char overlaps.
  pg_search_scope :search_for,
                  against: :name,
                  using: {
                    trigram: {
                      threshold: 0.2,
                      word_similarity: true
                    }
                  }

  # ---- Close / reopen ----
  #
  # Closing hides a board from every listing and cross-board aggregation while
  # leaving it fully intact and reachable by direct URL, so its owner can reopen
  # it. Deliberately NOT applied inside User#all_boards / #all_lists / #all_cards:
  # those back authorization (BoardsController#set_board,
  # CardsController#board_scoped_list), and scoping them would make a closed
  # board 404 — including the very page that offers Reopen. Filtering happens at
  # the listing/aggregation sites instead.
  scope :open,   -> { where(closed_at: nil) }
  scope :closed, -> { where.not(closed_at: nil) }

  # Limiting who adds people to admins turns the invite link off: any member could
  # have copied it. An admin can make a new one.
  before_update if: -> { members_manage_people_changed?(to: false) } do
    self.invite_token = nil
    invite_token_will_change! # one made since this was read goes too
  end

  def closed?
    closed_at.present?
  end

  def close!
    update!(closed_at: Time.current)
  end

  def reopen!
    update!(closed_at: nil)
  end

  # Duplicates this board — its labels, lists, active cards, members, avatar and
  # background — with `user` as the OWNER of the copy.
  #
  # LABEL REMAPPING is the whole reason this can't just loop List#copy_to. Labels
  # belong_to :board, and Card#copy_to's default `copy.label_ids = label_ids`
  # would attach THIS board's label rows to cards on the new board: cross-board
  # references that render the wrong labels and break the moment a source label is
  # renamed, recoloured or deleted. So new Label rows are created on the copy
  # first, a {source_label_id => new_label_id} map is built, and every card copy
  # translates through it.
  #
  # Copied:  description, background colour, tile and people settings, labels (as
  #          new rows), lists in position order, each list's ACTIVE
  #          cards with their full association tree, board_users, avatar and
  #          background (the SAME blobs — no re-upload, no Cloudinary round trip;
  #          the active_storage_attachments → blobs FK makes sharing safe, and
  #          this is exactly what card attachments already do).
  # Not copied: favourites (personal), closed_at (a copy is always open,
  #          regardless of the source), archived cards, comments, activities, card
  #          watchers AND board watchers (personal subscription — same reasoning
  #          as card copy; a board watcher is simply never referenced anywhere
  #          in this method, so there's nothing to strip).
  #
  # board_users ARE copied deliberately: those users already had access to the
  # source, and leaving them out would strand copied card_members on a board they
  # can't open — inconsistent state we'd then have to go and strip. They come
  # across as members, not admins: whoever made the copy decides who else can
  # delete it.
  #
  # One transaction for the entire board, so a failure part-way through can never
  # leave a half-copied board behind.
  #
  # Note the seeded-defaults dance: Board's after_create callback gives every new
  # board ten labels, which a copy must not keep. They're removed inside the
  # transaction before the real content is built. (New boards start with no
  # lists, as in Trello.)
  def copy_to(user:, name: nil)
    copy = nil

    transaction do
      copy = Board.create!(name: name.presence || "Copy of #{self.name}", user: user,
                           description: description, background_preset: background_preset,
                           show_complete_status: show_complete_status, card_covers: card_covers,
                           members_manage_people: members_manage_people)

      # seed_default_labels fired on create. A copy brings its own, so clear the
      # defaults rather than ending up with both.
      copy.labels.destroy_all

      label_map = labels.each_with_object({}) do |label, map|
        map[label.id] = copy.labels.create!(name: label.name, color: label.color).id
      end

      lists.order(:position).each do |list|
        list.copy_to(board: copy, name: list.name, user: user, label_map: label_map)
      end

      # The copier is skipped: they're the OWNER of the copy, so a board_users row
      # for them would be redundant (all_boards already covers owned boards, and
      # active_members uniq's the two lists). Everyone else who could see the
      # source can see the copy. Note the SOURCE's owner is not a board_user and
      # so does not carry across — the copy belongs to whoever made it.
      board_users.where.not(user_id: user.id).each do |bu|
        copy.board_users.create!(user_id: bu.user_id)
      end

      copy.avatar.attach(avatar.blob) if avatar.attached?
      copy.background.attach(background.blob) if background.attached?
    end

    copy
  end

  def favorited_by?(user)
    return false unless user
    board_favorites.exists?(user_id: user.id)
  end

  # Mirrors Card#watched_by? — same shape for the same kind of per-user toggle.
  # `exists?` costs one query per render, fine for the single board a page
  # shows; the boards-index tile calls this once per tile (see #watched_by?
  # in the tile partial), which is the same cost the favorite star already
  # pays per tile.
  def watched_by?(user)
    return false unless user
    board_watchers.exists?(user_id: user.id)
  end

  def owner?(user)
    return false unless user
    user_id == user.id
  end

  # The creator, or a member made an admin (Trello's Admin role).
  def admin?(user)
    return false unless user
    owner?(user) || user.admin_boards.exists?(id)
  end

  # Can `user` add and remove people here?
  def shareable_by?(user)
    return false unless user
    owner?(user) || user.boards_to_share.exists?(id)
  end

  # Everyone but the creator, whose own membership row (they once added their own
  # email) isn't one to change or remove: they're always on the board, as an admin.
  def memberships
    board_users.where.not(user_id: user_id).order(:id)
  end

  def admins
    [user] + memberships.where(admin: true).includes(user: { avatar_attachment: :blob }).map(&:user)
  end

  # The memberships `user` can remove, given that they can share the board. A
  # member can't remove an admin.
  def memberships_removable_by(user)
    admin?(user) ? memberships : memberships.where(admin: false)
  end

  # Nor cancel an invite to be one.
  def invitations_removable_by(user)
    admin?(user) ? invitations : invitations.where(admin_by: nil)
  end

  # Whatever changes who's on the board, or as what, takes turns on the board's own
  # row, so that each goes by how the last one left it, and no two can hold what the
  # other is waiting for. (Saving members_manage_people locks that row anyway.) Not
  # Rails' usual FOR UPDATE, which would hold up adding a list too.
  TURN = "FOR NO KEY UPDATE"

  def take_turn(&block) = with_lock(TURN, &block)

  # The same for several boards, until the transaction this is in ends. In order of
  # id, so that two can't each hold a board the other is waiting for.
  def self.take_turns(ids) = lock(TURN).where(id: ids).order(:id).pluck(:id)

  # A turn for `by`, who must be allowed to add and remove people when it comes
  # (or with admin: true, be an admin), whatever they were when they asked.
  # Otherwise RecordNotFound, which is a 404.
  def change_people(by:, admin: false)
    take_turn do
      raise ActiveRecord::RecordNotFound unless admin ? admin?(by) : shareable_by?(by)

      yield
    end
  end

  def active_members
    ([user] + members).uniq.reject(&:deactivated?)
  end

  # Seed the default Trello-style label palette on every new board so
  # users have something to pick from immediately.
  after_create :seed_default_labels

  # Index into BoardsHelper::BOARD_COVER_GRADIENTS, chosen in the create
  # popover. nil (older boards) falls back to an id-derived background.
  validates :background_preset, numericality: { only_integer: true, in: 0..7 }, allow_nil: true

  # Trello's board-level activity: see Activity#message for the actions.
  def log_activity(user, action, description = nil)
    board_activities.create!(user: user, action: action, description: description)
  end

  # What sharing the board with one address did (#share_with). status is one
  # of :added, :already_member, :owner, :deactivated (their account is, so
  # they weren't added), :invited, :reinvited, :recently_sent
  # (a resend inside BoardInvitation::RESEND_AFTER, not emailed),
  # :rate_limited (over BoardInviteSend::HOURLY_LIMIT, not emailed) or
  # :invalid;
  # emailed is false when an invite's email couldn't be sent; name is the
  # added member's display name.
  ShareResult = Data.define(:status, :email, :emailed, :name) do
    def initialize(status:, email:, emailed: true, name: nil) = super
  end

  # Trello's Share board. An address with an account joins the board at once
  # and is notified ("added you to this board"); one with no account gets an
  # invite, emailed with the link that joins (BoardInvitation). Sharing again
  # to a pending invite sends its email again. `admin` is the role they get.
  # RecordNotFound if `by` can't do this (#change_people).
  def share_with(email, by:, admin: false)
    email = email.to_s.strip.downcase
    user = User.find_by(email: email) # Devise stores emails downcased

    if user && user == self.user
      ShareResult.new(status: :owner, email: email)
    elsif user&.deactivated?
      # They can't sign in, and #active_members would leave them out.
      ShareResult.new(status: :deactivated, email: email)
    elsif user
      return ShareResult.new(status: :already_member, email: email) unless add(user, by: by, admin: admin)

      ShareResult.new(status: :added, email: email, name: user.display_name)
    else
      invite_by_email(email, by, admin)
    end
  end

  # Puts someone with an account on the board and tells them. True when they weren't
  # on it already. RecordNotFound if `by` can't do this (#change_people).
  def add(user, by:, admin: false)
    return false unless change_people(by: by, admin: admin) { add_member(user, admin: admin) }

    log_activity(by, "added_member", user.display_name)
    Notification.deliver(recipient: user, actor: by, notifiable: self, action: "added_to_board")
    true
  end

  # Trello's Join requests: `user`, who isn't on the board, asks its admins to add
  # them. Asking again while that's waiting does nothing. The admins are told in the
  # same turn, or it could be answered first (#finish_join_request).
  def ask_to_join(user)
    take_turn do
      next if user.reload.deactivated?
      next if owner?(user) || board_users.exists?(user: user) || join_requests.exists?(user: user)

      join_requests.create!(user: user)
      admins.reject(&:deactivated?).each do |admin|
        Notification.deliver(recipient: admin, actor: user, notifiable: self, action: "asked_to_join")
      end
    end
    # They may have closed their account before this was saved, and so not found it
    # (User#deactivate!).
    finish_join_request(user) if user.reload.deactivated?
  rescue ActiveRecord::RecordNotFound, ActiveRecord::InvalidForeignKey
    nil # the board, or their account, was deleted just now
  end

  # Once it's answered, or they're on the board some other way: what told the admins
  # about it goes too, as there's nothing left for them to do.
  def finish_join_request(user)
    return if join_requests.where(user: user).delete_all.zero?

    told = notifications.where(actor: user, action: "asked_to_join")
    unread = told.unread.includes(:recipient).map(&:recipient)
    told.delete_all
    unread.each { |admin| Notification.broadcast_badge_for(admin) }
  end

  # The board creation form's comma-separated invite list: one #share_with
  # each. The creator's own address is skipped like Share skips the owner.
  def invite_users(emails_string, inviter)
    emails_string.to_s.split(",").map(&:strip).reject(&:blank?)
                 .map { |email| share_with(email, by: inviter) }
  end

  # Joins `user` to the board, from an invite (which says as what) or the invite
  # link (always as a member): Trello's "joined this board". The owner already
  # has the board, and a member is already in: neither gets a second row or event.
  # True when they joined just now.
  def join(user, admin: false)
    return false if user == self.user
    return false unless add_member(user, admin: admin)

    log_activity(user, "joined_board")
    true
  end

  # #join from the invite link, if `token` is still it when their turn comes.
  def join_by_link(token, user)
    take_turn { invite_token == token && join(user) }
  end

  # Puts `user` on the board: true when they weren't already. One row per
  # person (a unique index): two requests at once (a double-clicked invite
  # link) can both find none, and the one whose insert loses finds the
  # winner's row instead. The insert has its own savepoint so that loss
  # doesn't abort a surrounding transaction (BoardInvitation#accept!).
  def add_member(user, admin: false)
    added =
      if board_users.exists?(user: user)
        false
      else
        begin
          transaction(requires_new: true) { board_users.create!(user: user, admin: admin) }
          true
        rescue ActiveRecord::RecordNotUnique
          false
        end
      end
    finish_with_invites(user)
    finish_join_request(user)
    added
  end

  # Drops the invites pending for `user`'s address, now that they're on the board.
  # One to be an admin outlives them being a member: emails aren't verified, so
  # only its link can make them one (BoardInvitation#accept!).
  def finish_with_invites(user)
    pending = invitations.where(email: user.email.downcase)
    pending = pending.where(admin_by: nil) unless admin?(user)
    pending.delete_all
  end

  # Trello's "Anyone with the link can join as a member". A new token
  # retires the old link; clearing it turns the link off.
  def regenerate_invite_link!
    update!(invite_token: SecureRandom.base58(32))
  end

  def delete_invite_link!
    update!(invite_token: nil)
  end

  private

  # #share_with to an address with no account: a pending invite, emailed.
  # Sharing again re-sends it once the resend wait is over. Each email takes
  # one of the sharer's hourly sends (BoardInviteSend).
  def invite_by_email(email, by, admin)
    invitation = invitations.find_or_initialize_by(email: email)
    # Sharing again can make it an admin's, but never a member's: Share's role menu
    # starts on Member, so a resend may not mean it. Its own menu can.
    invitation.change_role(admin: true, by: by) if admin && invitation.persisted?
    return ShareResult.new(status: :recently_sent, email: email) if invitation.recently_sent?
    if invitation.new_record?
      invitation.assign_attributes(inviter: by, admin_by: (by if admin))
      return ShareResult.new(status: :invalid, email: email, emailed: false) unless invitation.valid?
    end
    slot = BoardInviteSend.reserve(by)
    return ShareResult.new(status: :rate_limited, email: email, emailed: false) unless slot

    # The reserved send is given back whenever no email goes out.
    emailed = false
    begin
      if invitation.new_record?
        begin
          change_people(by: by, admin: admin) { invitation.save! }
        rescue ActiveRecord::RecordNotUnique
          # A double-submitted Share: the other request saved it and is
          # sending its email.
          return ShareResult.new(status: :recently_sent, email: email)
        end
      end

      status = invitation.previously_new_record? ? :invited : :reinvited
      log_activity(by, "invited_member") if status == :invited
      # Another request (a double-click) is sending it right now.
      return ShareResult.new(status: :recently_sent, email: email) unless invitation.claim_send

      emailed = invitation.deliver
    ensure
      slot.destroy unless emailed
    end
    ShareResult.new(status: status, email: email, emailed: emailed)
  end

  def seed_default_labels
    Label::COLORS.each { |color| labels.create!(color: color) }
  end

end
