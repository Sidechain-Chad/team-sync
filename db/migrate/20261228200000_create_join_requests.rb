# Trello's Join requests: someone who isn't on a board asks its admins to add them.
# Every ask is counted for the hourly limit, for a board that doesn't exist too, so
# those have a table of their own.
class CreateJoinRequests < ActiveRecord::Migration[7.1]
  def change
    create_table :join_requests do |t|
      t.references :board, null: false, foreign_key: true, index: false
      t.references :user, null: false, foreign_key: true
      t.timestamps
      t.index [:board_id, :user_id], unique: true
    end

    create_table :join_request_attempts do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.datetime :created_at, null: false
      t.index [:user_id, :created_at]
    end
  end
end
