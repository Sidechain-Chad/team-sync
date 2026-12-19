class AddCoverColorToCards < ActiveRecord::Migration[7.1]
  def change
    add_column :cards, :cover_color, :string
  end
end
