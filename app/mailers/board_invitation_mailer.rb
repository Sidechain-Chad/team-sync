# Trello's "invited you to a board" email: sent by Share board to an address
# with no account (Board#share_with), with the link that joins the board.
class BoardInvitationMailer < ApplicationMailer
  def invite(invitation)
    @invitation = invitation
    @board = invitation.board
    @inviter = invitation.inviter
    @link = accept_invitation_url(invitation.token)

    mail to: invitation.email,
         subject: "#{@inviter.display_name} invited you to #{@board.name} on TeamSync"
  end
end
