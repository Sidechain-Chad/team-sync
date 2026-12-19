# Trello-style covers. With neither column set a card keeps today's
# behaviour (its first image is the cover). cover_attachment_id pins a
# chosen image (Make cover); cover_removed means "no cover" (Remove cover)
# until another image is uploaded.
class AddCoverAttachmentIdToCards < ActiveRecord::Migration[7.1]
  def change
    add_column :cards, :cover_attachment_id, :bigint
    add_column :cards, :cover_removed, :boolean, default: false, null: false
  end
end
