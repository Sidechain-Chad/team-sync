# A user's emoji reaction to a comment (Trello's comment reactions).
class CommentReaction < ApplicationRecord
  # A fixed set rather than Trello's full picker: covers the common replies,
  # and the emoji is rendered into the page, so it is never free text.
  EMOJI = %w[👍 ❤️ 😂 🎉 😮 😢 👀 ✅].freeze

  belongs_to :comment
  belongs_to :user

  validates :emoji, inclusion: { in: EMOJI }
  validates :emoji, uniqueness: { scope: [:comment_id, :user_id] }
end
