# "Cancel my account" failed for anyone with a comment or any activity. Those stay,
# from nobody ("Deleted User"), as do the notifications other people got from them.
# The database does it, so that anything saved as the account goes is covered too.
class LetAccountsBeDeleted < ActiveRecord::Migration[7.1]
  def change
    change_column_null :comments, :user_id, true
    change_column_null :activities, :user_id, true

    [[:comments, :user_id, :nullify],
     [:activities, :user_id, :nullify],
     [:notifications, :actor_id, :nullify],
     [:cards, :assignee_id, :nullify],
     [:board_invitations, :admin_by_id, :nullify], # still an invite, to be a member
     [:board_invitations, :inviter_id, :cascade]].each do |table, column, on_delete|
      remove_foreign_key table, :users, column: column
      add_foreign_key table, :users, column: column, on_delete: on_delete
    end
  end
end
