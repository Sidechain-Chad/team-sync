# Trello: a closed board can be looked at, but not changed until it's reopened.
# The pages leave the editing controls out; this refuses the rest, such as a tab
# opened before the board was closed. What still works on a closed board skips
# it, in its own controller.
module ClosedBoards
  extend ActiveSupport::Concern

  MESSAGE = "This board is closed. Reopen it to make changes."

  OWN_ID = { "boards" => :board_id, "lists" => :list_id, "cards" => :card_id, "comments" => :comment_id }.freeze

  included do
    before_action :refuse_changes_to_closed_board, unless: -> { request.get? || request.head? }
  end

  private

  def refuse_changes_to_closed_board
    board = closed_board_named or return

    if request.format == :html && !request.xhr? # (html? is true for a turbo stream too)
      redirect_to board_path(board), alert: MESSAGE, status: :see_other
    else
      # Not a success: whoever moved a card has to see it put back.
      flash.now[:alert] = MESSAGE
      render turbo_stream: turbo_stream.replace("flash", partial: "shared/flash", formats: [:html]), status: :unprocessable_entity
    end
  end

  # Looks at everything the request names, because some records are found by
  # their own id whatever board or card the address goes through. Signed out, or
  # not theirs: left to the action, which asks for signing in or answers 404.
  def closed_board_named
    ids = params.slice(:board_id, :list_id, :card_id, :checklist_id, :comment_id).to_unsafe_h.symbolize_keys
    ids[OWN_ID[controller_name]] = params[:id] if OWN_ID.key?(controller_name) && params[:id]
    return if ids.empty? || !user_signed_in?

    ids.each do |key, id|
      board = boards_named(key, id).where.not(closed_at: nil).first
      return board if board
    end
    nil
  end

  def boards_named(key, id)
    case key
    when :board_id     then current_user.all_boards.where(id: id)
    when :list_id      then boards_of_lists(current_user.all_lists.where(id: id))
    when :card_id      then boards_of_cards(current_user.all_cards.where(id: id))
    when :checklist_id then boards_of_cards(Card.where(id: current_user.all_checklists.where(id: id).select(:card_id)))
    when :comment_id   then boards_of_cards(current_user.all_cards.where(id: Comment.where(id: id).select(:card_id)))
    end
  end

  def boards_of_cards(cards)
    boards_of_lists(List.where(id: cards.select(:list_id)))
  end

  def boards_of_lists(lists)
    Board.where(id: lists.select(:board_id))
  end
end
