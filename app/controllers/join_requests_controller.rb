# Asking to join a board you aren't on, from the page that opening it shows
# (join_requests/new), and its admins' answers, from Share.
class JoinRequestsController < ApplicationController
  include BoardSharing
  before_action :set_board, only: [:update, :destroy]

  # The answer mustn't say whether there is such a board, so a made-up one gets the
  # same as a real one, as quickly, the hourly limit included. A job looks for it.
  def create
    return redirect_to board_path(params[:board_id]) if current_user.all_boards.exists?(id: params[:board_id])

    unless JoinRequestAttempt.reserve(current_user)
      return redirect_to boards_path, alert: "You've asked to join a lot of boards in the last hour. Try again later."
    end

    AskToJoinJob.perform_later(current_user, params[:board_id])
    redirect_to boards_path, notice: "If that board exists, its admins have been asked. You'll get a notification if they add you."
  end

  def update
    admin = BoardUser::ROLES.fetch(params[:role]) { return head :bad_request }
    join_request = @board.join_requests.find(params[:id])

    join_request.accept!(by: current_user, admin: admin)
    redirect_to return_path, notice: "#{name_of(join_request)} added to the board#{" as an admin" if admin}."
  end

  def destroy
    join_request = @board.join_requests.find(params[:id])
    join_request.decline!(by: current_user)
    redirect_to return_path, notice: "#{name_of(join_request)}'s request was declined."
  end

  private

  # A notice is kept in a cookie, which can't hold more than 4 KB, and anyone can ask.
  def name_of(join_request) = join_request.user.display_name.truncate(100)

  def set_board
    @board = current_user.admin_boards.find(params[:board_id])
  end
end
