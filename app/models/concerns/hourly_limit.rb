# A log of something a user may do HOURLY_LIMIT times an hour, one row each time.
# The row goes back (destroy) if it didn't happen after all. Rows older than the
# hour are pruned as new ones are reserved.
module HourlyLimit
  extend ActiveSupport::Concern

  class_methods do
    # The new row, or nil when `user` has used the hour's. Locks their user row
    # first, so their reservations take turns: otherwise many at once could each
    # count under the limit and all go ahead. Not Rails' usual FOR UPDATE, which
    # would also wait for anything else being saved with their name on it.
    def reserve(user)
      transaction do
        User.where(id: user.id).lock("FOR NO KEY UPDATE").pick(:id)
        where(user_id: user.id, created_at: ...1.hour.ago).delete_all
        next nil if where(user_id: user.id, created_at: 1.hour.ago..).count >= self::HOURLY_LIMIT

        create!(user_id: user.id)
      end
    end
  end
end
