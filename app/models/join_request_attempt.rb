# One go at asking to join a board, for the hourly limit. Any board id counts, on a
# real board or not: a limit that only real ones used up would say which they are.
class JoinRequestAttempt < ApplicationRecord
  include HourlyLimit

  belongs_to :user

  HOURLY_LIMIT = 10
end
