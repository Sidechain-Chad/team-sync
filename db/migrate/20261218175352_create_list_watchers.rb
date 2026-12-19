# Trello's list "Watch": a user subscribed to every card on a list. Same shape
# as board_watchers / card_watchers.
class CreateListWatchers < ActiveRecord::Migration[7.1]
  def change
    create_table :list_watchers do |t|
      t.references :list, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
    add_index :list_watchers, [:list_id, :user_id], unique: true
  end
end
