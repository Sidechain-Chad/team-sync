# Trello's Join requests: someone who isn't on a board has asked its admins to add
# them (Board#ask_to_join). It goes as soon as it's answered, or they get on the
# board some other way (Board#finish_join_request).
class JoinRequest < ApplicationRecord
  belongs_to :board
  belongs_to :user

  # Adds them. RecordNotFound if `by` isn't an admin, or it's been answered or
  # they've closed their account by then.
  def accept!(by:, admin:)
    board.change_people(by: by, admin: true) do
      reload
      raise ActiveRecord::RecordNotFound if user.deactivated?

      board.add(user, by: by, admin: admin)
    end
  end

  def decline!(by:)
    board.change_people(by: by, admin: true) do
      reload
      board.finish_join_request(user)
    end
  end
end
