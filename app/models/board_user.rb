class BoardUser < ApplicationRecord
  belongs_to :board
  belongs_to :user

  ROLES = { "admin" => true, "member" => false }.freeze # Trello's names => is it an admin?

  # Someone who leaves a board (or is removed) loses access to it, so what
  # ties them to its cards goes too: otherwise their board, list and card
  # watches, and their card memberships, keep sending them notifications, card
  # titles included. Like Trello, they come off the board's cards. Their
  # notifications about the board, its cards and comments go as well, as
  # they name things they can no longer open, and so does their star on the
  # board. So do the pending invites they sent or were sent: whoever has an
  # invite's link can join with it. Only this board; archived lists and cards
  # count. Runs inside the destroy's transaction. BoardUsersController#destroy
  # and BoardsController#leave re-broadcast the affected tiles
  # (.broadcast_card_tiles).
  after_destroy :drop_ties_to_board

  # First, so that it's before anything it deletes is locked (Board#take_turn).
  before_destroy -> { Board.take_turns([board_id]) }

  # Makes them an admin or a member. RecordNotFound if `by` isn't an admin, or
  # they've left by then.
  def change_role(admin:, by:)
    board.change_people(by: by, admin: true) do
      reload
      set_role(admin: admin, by: by)
    end
  end

  # The change itself, in a turn already taken (BoardInvitation#accept!).
  def set_role(admin:, by:)
    return if admin == admin?

    update!(admin: admin)
    board.log_activity(by, admin ? "made_admin" : "made_member", user.display_name)
    if admin
      board.finish_with_invites(user)
    else
      # A member can't make anyone an admin, so nor can invites on their word.
      BoardInvitation.where(board_id: board_id, admin_by: user).update_all(admin_by_id: nil)
      # Nor answer who's asked to join.
      asked = board.notifications.where(recipient: user, action: "asked_to_join").delete_all
      Notification.broadcast_badge_for(user) if asked.positive?
    end
  end

  # The board's unused invites that they sent, or made an admin's.
  def invitations_sent
    pending = BoardInvitation.where(board_id: board_id)
    pending.where(inviter_id: user_id).or(pending.where(admin_by_id: user_id))
  end

  # Cards on this board the user is a member of (what removal changes on
  # screen). Read before the destroy.
  def member_card_ids
    CardMember.where(user_id: user_id, card_id: board_card_ids).pluck(:card_id)
  end

  # Leaving or being removed changes the avatars on those cards' tiles: send
  # every viewer of the board the fresh tiles. card_ids from #member_card_ids.
  def self.broadcast_card_tiles(board, card_ids)
    Card.with_board_page_includes.where(id: card_ids).find_each do |card|
      Turbo::StreamsChannel.broadcast_replace_to(board, target: card, partial: "cards/card", locals: { card: card, board: board })
    end
  end

  private

  def board_list_ids = List.where(board_id: board_id).select(:id)
  def board_card_ids = Card.where(list_id: board_list_ids).select(:id)

  # Their notifications about the board itself and its cards and comments
  # (archived ones included): each names something they can no longer open.
  # The number deleted.
  def drop_notifications
    mine = Notification.where(recipient_id: user_id)
    about_board = mine.where(notifiable_type: "Board", notifiable_id: board_id)
                      .or(mine.where(notifiable_type: "Card", notifiable_id: board_card_ids))
                      .or(mine.where(notifiable_type: "Comment", notifiable_id: Comment.where(card_id: board_card_ids).select(:id)))
    about_board.delete_all
  end

  def drop_ties_to_board
    # A stray row for the board's owner (they once added their own email):
    # the owner keeps the board, so nothing of theirs on it goes.
    return if user_id == board.user_id

    BoardWatcher.where(board_id: board_id, user_id: user_id).delete_all
    BoardFavorite.where(board_id: board_id, user_id: user_id).delete_all
    ListWatcher.where(user_id: user_id, list_id: board_list_ids).delete_all
    CardWatcher.where(user_id: user_id, card_id: board_card_ids).delete_all
    CardMember.where(user_id: user_id, card_id: board_card_ids).delete_all
    invitations_sent.or(BoardInvitation.where(board_id: board_id, email: user.email.downcase)).delete_all
    if drop_notifications.positive?
      Notification.broadcast_badge_for(user)
    end
  end
end
