class BoardUser < ApplicationRecord
  belongs_to :board
  belongs_to :user

  # Someone who leaves a board (or is removed) loses access to it, so their
  # watches on it go too: otherwise board, list and card watches keep sending
  # them notifications, card titles included. Only this board's watches;
  # archived lists count (every_list). Runs inside the destroy's transaction.
  after_destroy :drop_watches_on_board

  private

  def drop_watches_on_board
    lists = List.where(board_id: board_id).select(:id)
    BoardWatcher.where(board_id: board_id, user_id: user_id).delete_all
    ListWatcher.where(user_id: user_id, list_id: lists).delete_all
    CardWatcher.where(user_id: user_id, card_id: Card.where(list_id: lists).select(:id)).delete_all
  end
end
