# Share board's "Members can add and remove people" (Trello's Adding and removing
# members), for the board's admins.
class BoardPermissionsController < ApplicationController
  include BoardSharing

  def update
    @board = current_user.admin_boards.find(params[:board_id])
    allowed = params.require(:members_manage_people) == "1"
    link_turned_off = false
    @board.change_people(by: current_user, admin: true) do
      had_link = @board.invite_token.present?
      @board.update!(members_manage_people: allowed)
      link_turned_off = had_link && @board.invite_token.nil?
    end

    notice = "#{allowed ? "Members" : "Only admins"} can add and remove people now."
    notice += " The invite link was turned off." if link_turned_off
    redirect_to return_path, notice: notice
  end
end
