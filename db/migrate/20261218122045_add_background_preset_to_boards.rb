class AddBackgroundPresetToBoards < ActiveRecord::Migration[7.1]
  def change
    add_column :boards, :background_preset, :integer
  end
end
