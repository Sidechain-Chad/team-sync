# Share board: change what a pending invite is for, or cancel it, which stops its
# link working. The invite must be on that board: anything else is a 404.
class BoardInvitationsController < ApplicationController
  include BoardSharing

  # Only an admin says what someone's invited as, as with changing roles.
  def update
    @board = current_user.admin_boards.find(params[:board_id])
    invitation = @board.invitations.find(params[:id])
    admin = BoardUser::ROLES.fetch(params[:role]) { return head :bad_request }

    invitation.change_role(admin: admin, by: current_user)
    redirect_to return_path, notice: "#{invitation.email} is now invited as #{admin ? "an admin" : "a member"}."
  end

  # For whoever can add and remove people.
  def destroy
    @board = current_user.boards_to_share.find(params[:board_id])
    invitation = @board.change_people(by: current_user) do
      @board.invitations_removable_by(current_user).find(params[:id]).destroy!
    end

    redirect_to return_path, notice: "Invite to #{invitation.email} cancelled."
  end
end
