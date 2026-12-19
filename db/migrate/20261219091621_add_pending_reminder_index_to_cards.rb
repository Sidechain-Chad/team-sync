# The due-soon scan (DueSoonScanJob) now runs every 5 minutes. A partial
# index over the cards it can ever pick up keeps that from scanning the whole
# cards table each time. Built concurrently so the deploy doesn't lock cards.
class AddPendingReminderIndexToCards < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  def change
    add_index :cards, :due_date,
              where: "due_reminder_sent_at IS NULL AND completed = false AND archived_at IS NULL",
              name: "index_cards_on_due_date_pending_reminder",
              algorithm: :concurrently
  end
end
