# Trello's board menu > Settings: "Show complete status on card front" and
# "Card covers enabled", both on by default.
class AddDisplaySettingsToBoards < ActiveRecord::Migration[7.1]
  def change
    add_column :boards, :show_complete_status, :boolean, default: true, null: false
    add_column :boards, :card_covers, :boolean, default: true, null: false
  end
end
