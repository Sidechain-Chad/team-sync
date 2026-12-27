class TrackBoardInviteSends < ActiveRecord::Migration[7.1]
  def change
    # When the invite's email last went out: nil until a send succeeds, so a
    # failed send doesn't start the resend wait (Board#share_with).
    add_column :board_invitations, :sent_at, :datetime

    # One row per invite email sent, for the hourly limit. Separate from the
    # invites so cancelling one doesn't give the allowance back, and so
    # resends count too (BoardInviteSend).
    create_table :board_invite_sends do |t|
      t.references :sender, null: false, foreign_key: { to_table: :users }, index: false
      t.datetime :created_at, null: false
    end
    add_index :board_invite_sends, [:sender_id, :created_at]
  end
end
