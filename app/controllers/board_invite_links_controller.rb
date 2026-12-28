# Share board's "Anyone with the link can join as a member" (owner only, as
# managing members is): create or replace the link, or delete it. Replacing
# or deleting retires the old link at once.
class BoardInviteLinksController < ApplicationController
  before_action :authenticate_user!
  # Trello: who's on a closed board can still be changed.
  skip_before_action :refuse_changes_to_closed_board
  before_action :set_board

  def create
    @board.regenerate_invite_link!
    redirect_to return_path, notice: "Invite link ready. Anyone who has it can join the board."
  end

  def destroy
    @board.delete_invite_link!
    redirect_to return_path, notice: "Invite link deleted. The old link no longer works."
  end

  private

  def set_board
    @board = current_user.boards.find(params[:board_id])
  end

  def return_path
    params[:from_share].present? ? share_board_path(@board) : edit_board_path(@board)
  end
end
