# Trello's card templates (Make template in the card's actions).
class AddTemplateToCards < ActiveRecord::Migration[7.1]
  def change
    add_column :cards, :template, :boolean, null: false, default: false
  end
end
