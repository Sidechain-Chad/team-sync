# Trello's Share board to an email with no account: a pending invite. The
# invite email links to its token (InvitationsController#accept), and whoever
# opens it signed in, or signs up or in from it, joins the board. The token,
# not the address, is what lets someone in: this app doesn't verify emails,
# so anyone could sign up as an invited address.
class BoardInvitation < ApplicationRecord
  belongs_to :board
  belongs_to :inviter, class_name: "User"

  has_secure_token :token, length: 32

  # Limits on Share sending mail, as the subject carries a user-chosen board
  # name: sharing again to a pending address re-sends its email only
  # RESEND_AFTER its last send (sent_at, cleared if that send failed), and
  # one person can send at most BoardInviteSend::HOURLY_LIMIT invite emails
  # an hour, resends included (Board#share_with).
  RESEND_AFTER = 5.minutes

  def recently_sent?
    sent_at.present? && sent_at > RESEND_AFTER.ago
  end

  normalizes :email, with: ->(email) { email.strip.downcase }
  # One invite per address per board: the unique index enforces it (see
  # Board#share_with, which looks the invite up first).
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }

  # Claims this send: sets sent_at in one UPDATE that only matches while the
  # resend wait is over, so of two requests at once (a double-clicked Share)
  # only one goes on to email. False when another request has it.
  def claim_send
    now = Time.current
    claimed = self.class.where(id: id)
                        .where("sent_at IS NULL OR sent_at <= ?", now - RESEND_AFTER)
                        .update_all(sent_at: now)
    self.sent_at = now if claimed == 1
    claimed == 1
  end

  # Emails the invite (after #claim_send). False (and logged) when it
  # couldn't be sent, most likely because production has no SMTP settings
  # yet: the claim is released so it can be sent again at once, the invite
  # stays, and the owner is told so they can send the board's invite link
  # instead.
  def deliver
    BoardInvitationMailer.invite(self).deliver_now
    true
  rescue StandardError => e
    Rails.logger.error("Board invite email to #{email} failed: #{e.class}: #{e.message}")
    update_columns(sent_at: nil)
    false
  end

  # Joins the board as `user`, which uses the invite up. The owner or a
  # member opening the link (to check it, say) joins nothing, so the invite
  # stays for the person it was sent to. True when they joined. See Board#join.
  def accept!(user)
    transaction do
      joined = board.join(user)
      destroy! if joined
      joined
    end
  end
end
