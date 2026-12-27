# One invite email sent, by whoever shared: the record the hourly limit
# counts. Kept apart from BoardInvitation so cancelling an invite doesn't
# give the allowance back, and resends count too. Board#share_with reserves
# a send before mailing and releases it (destroy) if no email goes out.
# Rows older than the hour are pruned as new ones are reserved.
class BoardInviteSend < ApplicationRecord
  belongs_to :sender, class_name: "User"

  HOURLY_LIMIT = 20

  # The new row, or nil when `user` has used the hour's sends. Locks the
  # sender's user row first, so their reservations take turns: otherwise
  # many Shares at once could each count under the limit and all send.
  def self.reserve(user)
    transaction do
      User.where(id: user.id).lock.pick(:id)
      where(sender: user, created_at: ...1.hour.ago).delete_all
      next nil if where(sender: user, created_at: 1.hour.ago..).count >= HOURLY_LIMIT

      create!(sender: user)
    end
  end
end
