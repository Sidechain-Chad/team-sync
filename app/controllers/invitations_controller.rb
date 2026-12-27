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
    joined = invitation.accept!(current_user)
    redirect_to board_path(board), notice: (joined ? "You joined #{board.name}." : nil)
  end

  def join
    board = Board.find_by(invite_token: params[:token])
    return invalid_invite unless board

    unless user_signed_in?
      store_location_for(:user, request.fullpath)
      return redirect_to new_user_session_path,
                         notice: "Sign in to join #{board.name}, or sign up if you're new."
    end

    joined = board.join(current_user)
    redirect_to board_path(board), notice: (joined ? "You joined #{board.name}." : nil)
  end

  private

  def invalid_invite
    redirect_to root_path, alert: "That invite is no longer valid."
  end
end
