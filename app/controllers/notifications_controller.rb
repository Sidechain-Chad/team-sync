class NotificationsController < ApplicationController
  before_action :authenticate_user!

  # Renders the lazy-loaded dropdown feed (see the turbo-frame in
  # shared/_top_nav.html.erb) — fetched only when the bell opens, so this
  # query never runs on a normal page load.
  def index
    @notifications = feed
  end

  # Click-through: mark this one notification read, then land on its card.
  # Deliberately a GET-that-mutates rather than a PATCH + separate link —
  # this is the pragmatic Trello-style "click a notification -> go to the
  # thing", and the mutation (setting read_at) is idempotent and has no
  # meaningful side effect to protect against a stray re-fetch/crawl here
  # (an authenticated, same-user-scoped row flip, not a state change visible
  # to anyone else).
  #
  # The redirect lands on a data-turbo-frame="modal" link (see
  # notifications/_notification.html.erb), so its response only ever
  # replaces the modal frame — the badge in the top nav never sees it.
  # Broadcasting the updated count directly is what actually decrements it.
  def read
    notification = current_user.notifications.find(params[:id])
    if notification.read_at.nil?
      notification.update!(read_at: Time.current)
      Notification.broadcast_badge_for(current_user)
    end

    # An orphan has no card to land on, so card_path(nil) would raise. The feed
    # doesn't render these as links, but a stale tab or a bookmarked URL can
    # still reach here — mark it read (done above, which clears it from the
    # badge) and fall back to the boards index.
    if notification.orphaned?
      redirect_to boards_path, alert: "That notification's card is no longer available."
    elsif notification.action == "asked_to_join"
      redirect_to board_path(notification.notifiable, share: 1) # Share has the answers
    elsif notification.board_notification?
      redirect_to board_path(notification.notifiable)
    else
      redirect_to card_path(notification.card)
    end
  end

  # Trello's dot on each notification: marks it read, or back to unread.
  # Scoped find, so someone else's notification is a 404.
  def toggle_read
    notification = current_user.notifications.find(params[:id])
    notification.update!(read_at: notification.read? ? nil : Time.current)
    Notification.broadcast_badge_for(current_user)

    # The row's card heading is rendered by the list, so only the row itself
    # is replaced. preload! gives it what the row reads (actor, comment).
    preload!([notification])
    render turbo_stream: turbo_stream.replace(notification, partial: "notifications/notification",
                                                            locals: { notification: notification })
  end

  def read_all
    current_user.notifications.unread.update_all(read_at: Time.current)

    respond_to do |format|
      format.turbo_stream do
        # The list too, so every row loses its unread mark, not just the badge.
        @notifications = feed
        render turbo_stream: [
          turbo_stream.replace("notifications_badge", partial: "notifications/badge", locals: { count: 0 }),
          turbo_stream.update("notifications_list", partial: "notifications/list")
        ]
      end
    end
  end

  private

  # The popover's feed: 15 notifications, newest first, each with what its row
  # shows (the actor's avatar, the card with its board and list, a comment's
  # text). Unread ones get the places first: the badge counts them all and the
  # popover hides read ones by default, so a newer read one mustn't push an
  # unread one out.
  #
  # reject(&:orphaned?) is applied AFTER the limit, deliberately: filtering in
  # SQL isn't possible across a polymorphic association without a join per
  # type, and paging past orphans would make the query cost depend on how many
  # exist. Skipping them here means a feed of 15 can show fewer if some are
  # orphaned — acceptable, and far better than raising for the whole user.
  def feed
    unread_first = current_user.notifications.order(Arel.sql("read_at IS NOT NULL")).recent.limit(15)
    preload!(unread_first.sort_by(&:created_at).reverse).reject(&:orphaned?)
  end

  # notifiable is polymorphic (a Card, or a Comment on one), so the card and
  # its board and list are preloaded per type: a fixed number of queries
  # however many notifications there are.
  def preload!(notifications)
    preloader = ActiveRecord::Associations::Preloader
    preloader.new(records: notifications, associations: [:notifiable, { actor: { avatar_attachment: :blob } }]).call
    notifiables = notifications.map(&:notifiable).compact
    preloader.new(records: notifiables.grep(Card), associations: { list: :board }).call
    preloader.new(records: notifiables.grep(Comment), associations: { card: { list: :board } }).call
    notifications
  end
end
