class AddUniqueIndexToBoardUsers < ActiveRecord::Migration[7.1]
  # One membership per person per board. Without it, two joins at once (a
  # double-clicked invite link) both inserted a row, and removing the person
  # in Share deleted one and left them on the board through the other.
  def up
    # Keep each person's oldest row; drop any duplicates first.
    execute <<~SQL
      DELETE FROM board_users
      WHERE id IN (
        SELECT id FROM (
          SELECT id, ROW_NUMBER() OVER (PARTITION BY board_id, user_id ORDER BY id) AS n
          FROM board_users
        ) ranked
        WHERE n > 1
      )
    SQL
    add_index :board_users, [:board_id, :user_id], unique: true
  end

  def down
    remove_index :board_users, [:board_id, :user_id]
  end
end
