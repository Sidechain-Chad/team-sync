class BoardUsersController < ApplicationController
  include BoardSharing
  before_action :set_board, only: [:create, :destroy]

  # Trello's Share board (Board#share_with): an address with an account
  # joins now and is notified; one with no account is invited by email.
  def create
    admin = params[:role] == "admin"
    if admin && !@board.admin?(current_user)
      return redirect_to return_path, alert: "Only an admin can add someone as an admin."
    end

    result = @board.share_with(params[:email], by: current_user, admin: admin)
    flash_type, message = share_message(result)
    redirect_to return_path, flash_type => message
  end

  # Trello: only an admin changes roles, their own included.
  def update
    @board = current_user.admin_boards.find(params[:board_id])
    membership = @board.memberships.find(params[:id])
    admin = BoardUser::ROLES.fetch(params[:role]) { return head :bad_request }

    membership.change_role(admin: admin, by: current_user)
    notice = "#{membership.user.display_name} is now #{admin ? "an admin" : "a member"}."
    # Members here aren't meant to bring anyone in, and they could have copied it.
    if !admin && @board.invite_token && !@board.members_manage_people?
      notice += " They may still have the board's invite link: delete or replace it in Share to stop it being used."
    end
    redirect_to return_path, notice: notice
  end

  def destroy
    membership = card_ids = invited = nil
    @board.change_people(by: current_user) do
      membership = @board.memberships_removable_by(current_user).find(params[:id])
      card_ids = membership.member_card_ids
      invited = membership.invitations_sent.exists?
      membership.destroy!
    end

    # They came off these cards (BoardUser#drop_ties_to_board): update the
    # tiles for everyone viewing the board.
    BoardUser.broadcast_card_tiles(@board, card_ids)
    return redirect_to boards_path, notice: "You left #{@board.name}." if membership.user == current_user

    # Like Trello, the invite link still lets them back in: say how to stop it.
    notice = "Member removed."
    notice += " The invites they sent were cancelled." if invited
    notice += " They can still join with the board's invite link: delete or replace the link in Share to stop that." if @board.invite_token
    redirect_to return_path, notice: notice
  end

  private

  def share_message(result)
    email = result.email
    unsent = "The invite to #{email} couldn't be sent, because email isn't set up yet. " \
             "Send them the board's invite link instead."
    case result.status
    when :owner          then [:notice, @board.owner?(current_user) ? "You already own this board." : "#{email} is already on this board."]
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

  # Anyone who can't add and remove people on it gets a 404.
  def set_board
    @board = current_user.boards_to_share.find(params[:board_id])
  end
end
