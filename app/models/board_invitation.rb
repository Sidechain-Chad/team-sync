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
  # name: sharing again to a pending address re-sends its email only after
  # RESEND_AFTER, and one person can invite at most HOURLY_LIMIT new
  # addresses an hour (Board#share_with).
  RESEND_AFTER = 5.minutes
  HOURLY_LIMIT = 20

  def self.over_hourly_limit?(user)
    where(inviter: user).where(created_at: 1.hour.ago..).count >= HOURLY_LIMIT
  end

  normalizes :email, with: ->(email) { email.strip.downcase }
  # One invite per address per board: the unique index enforces it (see
  # Board#share_with, which looks the invite up first).
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }

  # Emails the invite. False (and logged) when it couldn't be sent, most
  # likely because production has no SMTP settings yet: the invite stays,
  # and the owner is told so they can send the board's invite link instead.
  def deliver
    BoardInvitationMailer.invite(self).deliver_now
    true
  rescue StandardError => e
    Rails.logger.error("Board invite email to #{email} failed: #{e.class}: #{e.message}")
    false
  end

  # Joins the board as `user` and uses the invite up. See Board#join.
  def accept!(user)
    transaction do
      destroy!
      board.join(user)
    end
  end
end
