# Trello's board roles: who is an admin (the board's creator always is, without a
# row saying so), and whether members can add and remove people, as they can on
# Trello unless an admin limits it. An invite to be an admin names the admin who
# vouches for it, so it can go when they do.
class AddBoardRoles < ActiveRecord::Migration[7.1]
  def change
    add_column :board_users, :admin, :boolean, default: false, null: false
    add_reference :board_invitations, :admin_by, foreign_key: { to_table: :users }
    add_column :boards, :members_manage_people, :boolean, default: true, null: false
  end
end
