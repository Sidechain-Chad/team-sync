class BoardUsersController < ApplicationController
  before_action :authenticate_user!
  # Trello: who's on a closed board can still be changed.
  skip_before_action :refuse_changes_to_closed_board
  before_action :set_board

  # Trello's Share board (Board#share_with): an address with an account
  # joins now and is notified; one with no account is invited by email.
  def create
    result = @board.share_with(params[:email], by: current_user)
    flash_type, message = share_message(result)
    redirect_to return_path, flash_type => message
  end

  def destroy
    # Allow removing a member
    board_user = @board.board_users.find(params[:id])
    card_ids = board_user.member_card_ids
    board_user.destroy

    # They came off these cards (BoardUser#drop_ties_to_board): update the
    # tiles for everyone viewing the board.
    BoardUser.broadcast_card_tiles(@board, card_ids)

    # Like Trello, the invite link still lets them back in: say how to stop it.
    notice = "Member removed."
    notice += " They can still join with the board's invite link: delete or replace the link in Share to stop that." if @board.invite_token
    redirect_to return_path, notice: notice
  end

  private

  def share_message(result)
    email = result.email
    unsent = "The invite to #{email} couldn't be sent, because email isn't set up yet. " \
             "Send them the board's invite link instead."
    case result.status
    when :owner          then [:notice, "You already own this board."]
    when :added          then [:notice, "#{result.name} added to the board."]
    when :already_member then [:notice, "#{email} is already on this board."]
    when :deactivated    then [:alert, "The account for #{email} is deactivated, so they can't be added to the board."]
    when :invited        then result.emailed ? [:notice, "Invite sent to #{email}."] : [:alert, unsent]
    when :reinvited      then result.emailed ? [:notice, "Invite sent again to #{email}."] : [:alert, unsent]
    when :recently_sent  then [:notice, "An invite was just sent to #{email}. You can send it again in a few minutes."]
    when :rate_limited   then [:alert, "You've sent too many invites in the last hour. Try again later, or send the board's invite link."]
    else                      [:alert, "That doesn't look like an email address."]
    end
  end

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
