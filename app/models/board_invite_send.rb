# One invite email sent, by whoever shared: the record the hourly limit
# counts. Kept apart from BoardInvitation so cancelling an invite doesn't
# give the allowance back, and resends count too. Board#share_with reserves
# a send before mailing and releases it (destroy) if no email goes out.
class BoardInviteSend < ApplicationRecord
  include HourlyLimit

  belongs_to :sender, class_name: "User"
  alias_attribute :user_id, :sender_id

  HOURLY_LIMIT = 20
end
