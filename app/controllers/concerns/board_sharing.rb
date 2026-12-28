# What the controllers behind Share board have in common.
module BoardSharing
  extend ActiveSupport::Concern

  OUT_OF_DATE = "That couldn't be done, because this board's members have changed. Here they are now."

  included do
    before_action :authenticate_user!
    # Trello: who's on a closed board can still be changed.
    skip_before_action :refuse_changes_to_closed_board
    rescue_from ActiveRecord::RecordNotFound, with: :show_share_again
  end

  private

  # Someone or something Share still showed is gone, or they can't change it any
  # more. A 404 has nothing to put in the dialog, so it's shown again as it is
  # now. Still a 404 anywhere else, and for a board they aren't on.
  def show_share_again(not_found)
    board = current_user.all_boards.find_by(id: params[:board_id]) if params[:from_share].present?
    raise not_found unless board

    redirect_to share_board_path(board), alert: OUT_OF_DATE
  end

  # From the Share dialog (boards/share, inside the modal frame), go back to
  # it; from the settings page, back there.
  def return_path
    params[:from_share].present? ? share_board_path(@board) : edit_board_path(@board)
  end
end
