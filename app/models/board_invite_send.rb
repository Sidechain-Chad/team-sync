# One invite email sent (or tried), by whoever shared: the record the hourly
# limit counts. Kept apart from BoardInvitation so cancelling an invite
# doesn't give the allowance back, and resends count too. Rows older than
# the hour are pruned as new ones are recorded.
class BoardInviteSend < ApplicationRecord
  belongs_to :sender, class_name: "User"

  HOURLY_LIMIT = 20

  def self.limit_reached?(user)
    where(sender: user, created_at: 1.hour.ago..).count >= HOURLY_LIMIT
  end

  def self.record(user)
    where(sender: user, created_at: ...1.hour.ago).delete_all
    create!(sender: user)
  end
end
