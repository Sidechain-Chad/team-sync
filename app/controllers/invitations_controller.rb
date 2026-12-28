# Opening a Trello-style invite: the link in an invite email (#accept, a
# BoardInvitation's token) or a board's invite link (#join, its
# invite_token). Signed in, you join the board and land on it. Signed out,
# Devise remembers this URL (store_location_for) and sends you to sign up or
# in; its after-sign-in redirect brings you back here to join.
#
# Only the token lets anyone in. The app doesn't verify email addresses, so
# an invite is accepted by whoever holds its link, as with Trello's.
class InvitationsController < ApplicationController
  def accept
    invitation = BoardInvitation.find_by(token: params[:token])
    return invalid_invite unless invitation

    unless user_signed_in?
      store_location_for(:user, request.fullpath)
      return redirect_to new_user_registration_path(email: invitation.email),
                         notice: "Sign up to join #{invitation.board.name}, or sign in if you already have an account."
    end

    board = invitation.board
    notice = case invitation.accept!(current_user)
             when :joined     then "You joined #{board.name}."
             when :made_admin then "You're now an admin of #{board.name}."
             end
    # Cancelled just now, unless it was their own other click that used it.
    return invalid_invite unless notice || current_user.all_boards.exists?(board.id)

    redirect_to board_path(board), notice: notice
  end

  def join
    board = Board.find_by(invite_token: params[:token])
    return invalid_invite unless board

    unless user_signed_in?
      store_location_for(:user, request.fullpath)
      return redirect_to new_user_session_path,
                         notice: "Sign in to join #{board.name}, or sign up if you're new."
    end

    joined = board.join_by_link(params[:token], current_user)
    return invalid_invite unless joined || current_user.all_boards.exists?(board.id) # turned off just now

    redirect_to board_path(board), notice: (joined ? "You joined #{board.name}." : nil)
  end

  private

  def invalid_invite
    redirect_to root_path, alert: "That invite is no longer valid."
  end
end
