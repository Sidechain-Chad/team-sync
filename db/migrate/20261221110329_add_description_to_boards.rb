# Trello's board menu > About this board: the board's description.
class AddDescriptionToBoards < ActiveRecord::Migration[7.1]
  def change
    add_column :boards, :description, :text
  end
end
