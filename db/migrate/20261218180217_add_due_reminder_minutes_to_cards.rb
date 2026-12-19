class AddDueReminderMinutesToCards < ActiveRecord::Migration[7.1]
  def change
    add_column :cards, :due_reminder_minutes, :integer
  end
end
