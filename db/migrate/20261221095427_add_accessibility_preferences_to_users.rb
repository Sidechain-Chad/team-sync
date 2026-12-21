# Trello's Settings > Accessibility: "Enable keyboard shortcuts" (on by
# default) and "Colorblind friendly mode" (off by default).
class AddAccessibilityPreferencesToUsers < ActiveRecord::Migration[7.1]
  def change
    add_column :users, :keyboard_shortcuts, :boolean, default: true, null: false
    add_column :users, :colorblind, :boolean, default: false, null: false
  end
end
