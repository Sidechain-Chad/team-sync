# Trello's board menu > Print, export, and share > Export as JSON: everything
# on a board in one JSON file, archived lists and cards included (each
# flagged). Member names, never email addresses. Attachments are listed by
# name only: their URLs are signed and would expire.
#
# Fixed query cost: every association is preloaded, so it doesn't grow with
# the number of cards (BoardsControllerTest pins it).
class BoardExport
  def initialize(board)
    @board = board
  end

  def as_json(*)
    lists = @board.every_list.order(:position).to_a
    cards = Card.where(list_id: lists.map(&:id))
                .includes(:card_labels, :card_members, :links, { attachments_attachments: :blob },
                          { checklists: :checklist_items }, { comments: :user })
                .order(:list_id, :position).to_a
    members = [@board.user, *@board.members].uniq

    {
      id: @board.id,
      name: @board.name,
      description: @board.description,
      closed: @board.closed?,
      created_at: @board.created_at,
      exported_at: Time.current,
      members: members.map { |user| { id: user.id, name: user.display_name } },
      labels: @board.labels.order(:id).map { |label| { id: label.id, name: label.name, color: label.color } },
      lists: lists.map { |list| { id: list.id, name: list.name, position: list.position, archived: list.archived_at.present? } },
      cards: cards.map { |card| card_json(card) }
    }
  end

  private

  def card_json(card)
    {
      id: card.id,
      name: card.title,
      description: card.description,
      list_id: card.list_id,
      position: card.position,
      complete: card.completed?,
      archived: card.archived_at.present?,
      template: card.template?,
      start: card.start_date,
      due: card.due_date,
      cover_color: card.cover_color,
      location: card.location? ? { name: card.location_name, address: card.location_address, latitude: card.latitude, longitude: card.longitude } : nil,
      label_ids: card.card_labels.map(&:label_id),
      member_ids: card.card_members.map(&:user_id),
      checklists: card.checklists.map do |checklist|
        { name: checklist.title, items: checklist.checklist_items.map { |item| { name: item.content, complete: item.completed? } } }
      end,
      comments: card.comments.sort_by(&:created_at).map do |comment|
        { author: comment.user&.display_name, text: comment.content, created_at: comment.created_at }
      end,
      attachments: card.attachments.map { |attachment| { name: attachment.filename.to_s, content_type: attachment.content_type } },
      links: card.links.map { |link| { title: link.title, url: link.url } },
      created_at: card.created_at,
      updated_at: card.updated_at
    }
  end
end
