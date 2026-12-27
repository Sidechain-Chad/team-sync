class CreateBoardInvitations < ActiveRecord::Migration[7.1]
  def change
    # Trello's Share board to an email with no account: a pending invite,
    # accepted through its token (emailed to that address).
    create_table :board_invitations do |t|
      t.references :board, null: false, foreign_key: true
      t.references :inviter, null: false, foreign_key: { to_table: :users }
      t.string :email, null: false
      t.string :token, null: false
      t.timestamps
    end
    add_index :board_invitations, :token, unique: true
    add_index :board_invitations, [:board_id, :email], unique: true

    # Trello's "Anyone with the link can join as a member": nil until the
    # owner creates a link, replaced or cleared to retire the old one.
    add_column :boards, :invite_token, :string
    add_index :boards, :invite_token, unique: true
  end
end
