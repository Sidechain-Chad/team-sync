# Trello's board-level activity (created this board, added <list> to this
# board, ...): an Activity can now belong to a board instead of a card. Card
# events keep card_id and leave board_id NULL, so existing rows and every
# card-scoped query are untouched; board events set board_id with no card.
class AddBoardToActivities < ActiveRecord::Migration[7.1]
  def change
    add_reference :activities, :board, foreign_key: true, null: true
    change_column_null :activities, :card_id, true
    add_check_constraint :activities, "card_id IS NOT NULL OR board_id IS NOT NULL",
                         name: "activities_card_or_board"
  end
end
