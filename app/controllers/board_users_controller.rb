class BoardUsersController < ApplicationController
  before_action :authenticate_user!
  before_action :set_board

  def create
    # 1. Find the user by the email address typed in the form
    user = User.find_by(email: params[:email])

    # 2. Check if user exists
    if user == @board.user
      # The owner already has the board; a membership row would only show up
      # as a removable "member" (as Board#invite_users skips the inviter).
      redirect_to return_path, notice: "You already own this board."
    elsif user
      # 3. Create the connection (unless they are already connected)
      membership = @board.board_users.find_or_create_by(user: user)
      @board.log_activity(current_user, "added_member", user.display_name) if membership.previously_new_record?
      redirect_to return_path, notice: "#{user.display_name} added to the board."
    else
      redirect_to return_path, alert: "User not found. Check the email."
    end
  end

  def destroy
    # Allow removing a member
    board_user = @board.board_users.find(params[:id])
    card_ids = board_user.member_card_ids
    board_user.destroy

    # They came off these cards (BoardUser#drop_ties_to_board): update the
    # tiles for everyone viewing the board.
    BoardUser.broadcast_card_tiles(@board, card_ids)

    redirect_to return_path, notice: "Member removed."
  end

  private

  # From the Share dialog (boards/share, inside the modal frame), go back to
  # it; from the settings page, back there.
  def return_path
    params[:from_share].present? ? share_board_path(@board) : edit_board_path(@board)
  end

  def set_board
    # Security: Ensure only the Board Owner can add/remove people
    @board = current_user.boards.find(params[:board_id])
  end
end
