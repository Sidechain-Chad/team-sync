# A user watching a list (Trello's list menu "Watch"): notified about every
# card on it without being on any of them. Same shape as BoardWatcher.
class ListWatcher < ApplicationRecord
  belongs_to :list
  belongs_to :user

  validates :list_id, uniqueness: { scope: :user_id }
end
