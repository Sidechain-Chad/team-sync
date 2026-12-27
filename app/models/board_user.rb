class BoardUser < ApplicationRecord
  belongs_to :board
  belongs_to :user

  # Someone who leaves a board (or is removed) loses access to it, so what
  # ties them to its cards goes too: otherwise their board, list and card
  # watches, and their card memberships, keep sending them notifications, card
  # titles included. Like Trello, they come off the board's cards. Their
  # "added you to this board" notification goes as well, as it names a board
  # they can no longer open. Only this
  # board; archived lists and cards count. Runs inside the destroy's
  # transaction. BoardUsersController#destroy and BoardsController#leave
  # re-broadcast the affected tiles (.broadcast_card_tiles).
  after_destroy :drop_ties_to_board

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

  def drop_ties_to_board
    # A stray row for the board's owner (they once added their own email):
    # the owner keeps the board, so nothing of theirs on it goes.
    return if user_id == board.user_id

    BoardWatcher.where(board_id: board_id, user_id: user_id).delete_all
    ListWatcher.where(user_id: user_id, list_id: board_list_ids).delete_all
    CardWatcher.where(user_id: user_id, card_id: board_card_ids).delete_all
    CardMember.where(user_id: user_id, card_id: board_card_ids).delete_all
    deleted = Notification.where(recipient_id: user_id, notifiable_type: "Board", notifiable_id: board_id).delete_all
    Notification.broadcast_badge_for(user) if deleted.positive?
  end
end
