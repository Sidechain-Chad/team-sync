# Share board: the owner cancels a pending invite. Its link stops working.
class BoardInvitationsController < ApplicationController
  before_action :authenticate_user!
  # Trello: who's on a closed board can still be changed.
  skip_before_action :refuse_changes_to_closed_board

  def destroy
    # Owner only, and the invite must be on that board: anything else is a 404.
    board = current_user.boards.find(params[:board_id])
    invitation = board.invitations.find(params[:id])
    invitation.destroy!

    redirect_to (params[:from_share].present? ? share_board_path(board) : edit_board_path(board)),
                notice: "Invite to #{invitation.email} cancelled."
  end
end
