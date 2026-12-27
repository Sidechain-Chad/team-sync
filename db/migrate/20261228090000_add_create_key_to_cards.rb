class AddCreateKeyToCards < ActiveRecord::Migration[7.1]
  # Sent by the add-card boxes, so that a card sent again because its answer
  # never arrived isn't added twice (CardsController#create).
  def change
    add_column :cards, :create_key, :string
    add_index :cards, :create_key, unique: true
  end
end
