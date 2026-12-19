# Trello's link attachments: a URL (with optional display text) attached to a
# card alongside its files. links_count feeds the tile's paperclip badge
# without a query per card.
class CreateCardLinks < ActiveRecord::Migration[7.1]
  def change
    create_table :card_links do |t|
      t.references :card, null: false, foreign_key: true
      t.references :user, null: true, foreign_key: { on_delete: :nullify }
      t.string :url, null: false, limit: 2048
      t.string :title
      t.timestamps
    end
    add_column :cards, :links_count, :integer, null: false, default: 0
  end
end
