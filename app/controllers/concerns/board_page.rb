# Loads everything the board canvas (boards/show) needs. Shared by
# BoardsController#show and CardsController#show, which renders the same page
# when a card URL is opened directly, with the card modal on top (Trello
# behaviour: a card link always shows the card over its board).
module BoardPage
  extend ActiveSupport::Concern

  RECENT_BOARDS_LIMIT = 6

  private

  def prepare_board_page(board)
    @board = board
    @board_page = true

    # Preload the header's member-strip avatars onto the already-loaded
    # @board — a fixed cost (owner + members, independent of card count),
    # not a per-card N+1 like the includes below.
    ActiveRecord::Associations::Preloader.new(
      records: [@board],
      associations: { user: { avatar_attachment: :blob }, members: { avatar_attachment: :blob } }
    ).call

    # Eager-load everything the board view needs so each card on the page
    # doesn't fire its own queries for labels, members, checklist items, etc.
    # Comments aren't loaded here — the card partial only needs the count,
    # which reads from Card#comments_count (a counter cache), not the rows.
    @lists = @board.lists
                   .includes(active_cards: Card::BOARD_PAGE_INCLUDES)
                   .order(:position)

    # Stash the most recently viewed board id in session. The planner
    # uses this to offer a "back to <board>" link, since /planner has no
    # inherent board context of its own.
    session[:last_board_id] = @board.id
    track_recent_board(@board)
  end

  # Session-scoped LRU of recently visited board ids, most-recent first.
  # Per-browser and cleared on logout — acceptable for now. If cross-device
  # recency is ever wanted, upgrade path is a `board_visits` table instead
  # of this session list.
  def track_recent_board(board)
    ids = session[:recent_board_ids] || []
    ids = ids.reject { |id| id == board.id }
    ids.unshift(board.id)
    session[:recent_board_ids] = ids.first(RECENT_BOARDS_LIMIT)
  end
end
