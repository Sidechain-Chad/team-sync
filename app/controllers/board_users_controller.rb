class BoardUsersController < ApplicationController
  before_action :authenticate_user!
  before_action :set_board

  def create
    # 1. Find the user by the email address typed in the form
    user = User.find_by(email: params[:email])

    # 2. Check if user exists
    if user
      # 3. Create the connection (unless they are already connected)
      @board.board_users.find_or_create_by(user: user)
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
    Card.with_board_page_includes.where(id: card_ids).find_each do |card|
      Turbo::StreamsChannel.broadcast_replace_to(@board, target: card, partial: "cards/card", locals: { card: card })
    end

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
