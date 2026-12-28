class Activity < ApplicationRecord
  belongs_to :user, optional: true
  # A card event has a card. A board event (Trello's "created this board",
  # "added <list> to this board", ...) has a board and no card; see
  # Board#log_activity. The DB enforces one or the other
  # (activities_card_or_board).
  belongs_to :card, optional: true
  belongs_to :board, optional: true

  validates :action, presence: true
  validate :card_or_board

  after_create_commit if: :card_id do
    broadcast_prepend_to card, target: "activities_and_comments", partial: "activities/activity"
  end

  def board_event? = card_id.nil?

  def message
    case action
    # Board events, in Trello's words (trello.com board activity, 2026-12-23
    # and 2026-12-24).
    # description holds the name at the time: the list's or member's name, or
    # the board's old name for a rename.
    when "created_board"
      "created this board"
    when "renamed_board"
      "renamed this board (from #{description})"
    when "changed_board_description"
      "changed description of this board"
    when "added_list"
      "added #{description} to this board"
    when "archived_list"
      "archived list #{description}"
    when "restored_list"
      "sent list #{description} to the board"
    when "closed_board"
      "closed this board"
    when "reopened_board"
      "re-opened this board"
    when "added_member"
      "added #{description} to this board"
    # Trello names no one here: the invitee has no account yet.
    when "invited_member"
      "invited an unconfirmed member to this board"
    when "joined_board"
      "joined this board"
    when "made_admin"
      "made #{description} an admin of this board"
    when "made_member"
      "made #{description} a normal member of this board"
    when "created"
      "created this card"
    when "moved"
      "moved this card from #{description}"
    when "added_checklist"
      "added checklist #{description} to this card"
    when "completed_checklist_item"
      "completed #{description} on this card"
    when "added_attachment"
      "attached #{description} to this card"
    when "edited_description"
      "edited the description"
    when "set_due_date"
      "set the due date to #{description}"
    when "removed_due_date"
      "removed the due date"
    when "completed_card"
      "marked this card as complete"
    when "uncompleted_card"
      "marked this card as incomplete"
    when "renamed"
      "renamed this card to \"#{description}\""
    when "archived"
      "archived this card"
    when "unarchived"
      "restored this card from the archive"
    when "copied"
      "copied this card from \"#{description}\""
    else
      # Defensive fallback so old rows from before the cleanup never render
      # as a blank row in the feed.
      description.presence || "made a change to this card"
    end
  end

  private

  def card_or_board
    errors.add(:base, "Activity needs a card or a board") if card_id.nil? && board_id.nil? && card.nil? && board.nil?
  end
end
