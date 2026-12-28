# Share board's "Anyone with the link can join as a member", for whoever can add
# and remove people: create or replace the link, or delete it. Replacing or
# deleting retires the old link at once.
class BoardInviteLinksController < ApplicationController
  include BoardSharing
  before_action :set_board

  def create
    @board.change_people(by: current_user) { @board.regenerate_invite_link! }
    redirect_to return_path, notice: "Invite link ready. Anyone who has it can join the board."
  end

  def destroy
    @board.change_people(by: current_user) { @board.delete_invite_link! }
    redirect_to return_path, notice: "Invite link deleted. The old link no longer works."
  end

  private

  def set_board
    @board = current_user.boards_to_share.find(params[:board_id])
  end
end
