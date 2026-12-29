class BoardsController < ApplicationController
  include BoardPage

  before_action :authenticate_user!
  # What still works on a closed board (Trello): bringing it back or getting rid
  # of it, taking a copy, leaving it, and your own star and watch.
  skip_before_action :refuse_changes_to_closed_board, only: [:reopen, :close, :destroy, :copy, :leave, :toggle_favorite, :toggle_watch]
  before_action :offer_to_ask, only: [:show]
  before_action :set_board, only: [:show, :edit, :update, :archive, :activity, :map, :edit_title, :share, :about, :export]
  # Closing, reopening and deleting a board are for its admins (Trello): a member
  # can view and use a board but not close it out from under everyone.
  before_action :set_admin_board, only: [:destroy, :close, :reopen]

  def index
    # Held to Trello's boards page: a Starred boards section up top, then
    # Recently viewed, then the boards themselves in plain alphabetical order
    # (starring doesn't move a board within its section; the Starred section
    # is where starred boards come first).
    #
    # Every section here is `.open` — a closed board vanishes from the index
    # entirely (owned, shared, starred and recently-viewed alike) and is reached
    # only via #closed or its direct URL.
    @owned_boards = current_user.boards.open.order(:name, :id)
    @shared_boards = current_user.shared_boards.open.order(:name, :id)

    # Starred boards (owned or shared), most recently starred first. They still
    # appear in their home section below too — same as Trello.
    # `.open` matters here specifically: favouriting is independent of closing,
    # so a starred board that gets closed would otherwise keep its Starred tile.
    @starred_boards = starred_boards_scope

    # Trello shows one row of four, the most recent first.
    @recent_boards = recently_viewed_boards.first(4)
  end

  def show
    prepare_board_page(@board)
    # From "asked to join this board", which Share has the answers to.
    @open_card_src = share_board_path(@board) if params[:share]
  end

  def archive
    # All archived cards on this board, newest first.
    @archived_cards = Card.archived
                          # every_list: an archived card stays here even after
                          # its list is archived (Board#lists leaves those out).
                          .where(list_id: @board.every_list.select(:id))
                          .includes(:list, :labels, :members)
                          .order(updated_at: :desc)

    # Trello's Archived items is a panel over the board: when asked for by
    # the board page's panel frame, answer with just that.
    @archived_lists = @board.archived_lists.includes(:active_cards)
    render :archive_panel if turbo_frame_request_id == "board_panel"
  end

  FEED_LIMIT = 50

  # Board-level feed of everything that happened on this board and its cards:
  # Activity rows merged with Comments.
  #
  # Comments are merged at READ time rather than logged as Activity rows on
  # create. Logging would make every comment appear TWICE in the card modal,
  # which already merges comments and activities into one feed (see
  # CardsController#show's @feed) — and would duplicate the same content across
  # two tables.
  #
  # Comments and card events are reached through cards -> lists -> board. The
  # board's own events (board renamed, list added: Board#log_activity) carry a
  # board_id and no card.
  #
  # Each side is fetched `offset + FEED_LIMIT` deep before merging: that's what
  # guarantees the merged page is correct no matter how the two interleave (if
  # one side supplied every row, taking fewer from it could drop a row that
  # belongs).
  #
  # Pagination is offset/page-based, deliberately NOT a created_at cursor.
  # #archive_all_cards writes one Activity per card inside the same second, so
  # timestamp ties are routine rather than theoretical, and a `created_at <`
  # cursor would skip or repeat tied rows. A composite (created_at, id) cursor
  # doesn't rescue it either: the feed merges two tables with independent id
  # spaces, so there's no single id sequence to tie-break against.
  #
  # The cost of offset paging is that the fetch grows with depth — page 5 reads
  # 250 rows per side to render 50. Fine at this scale; if this feed ever gets
  # genuinely large, the fix is a real keyset cursor over a unified feed view,
  # not a deeper offset.
  #
  # The eager loads are what keep this fixed-cost — :user (+ its avatar blob,
  # since actors differ row to row, unlike the account feed's single user) and
  # card: :list for the "<card> in <list>" line. Two base queries instead of
  # one is a fixed cost, independent of row count.
  def activity
    @page  = feed_page
    offset = (@page - 1) * FEED_LIMIT
    depth  = offset + FEED_LIMIT

    # every_list: history of cards in archived lists stays in the feed.
    card_ids = Card.where(list_id: @board.every_list.select(:id)).select(:id)
    # Trello's All / Comments switch.
    @comments_only = params[:filter] == "comments"

    # `id: :desc` as a secondary sort is load-bearing, not cosmetic: without it
    # the DB's order among rows sharing a created_at is unspecified, so the
    # LIMIT could cut a tied group differently on two requests and page 2 would
    # repeat or skip a row. Within one table (created_at, id) is a total order.
    # Card events on this board's cards, plus the board's own events (Trello's
    # "added <list> to this board" and the like, Board#log_activity).
    activities = Activity
                   .where(card_id: card_ids).or(Activity.where(board_id: @board.id, card_id: nil))
                   .includes(:user, { user: { avatar_attachment: :blob } }, card: :list)
                   .order(created_at: :desc, id: :desc)
                   .limit(depth)

    comments = Comment
                 .where(card_id: card_ids)
                 .includes(:user, { user: { avatar_attachment: :blob } }, card: :list)
                 .order(created_at: :desc, id: :desc)
                 .limit(depth)

    # Same shape the card modal's @feed uses: merge, sort desc, slice. The view
    # switches partial on the row's class.
    merged = ((@comments_only ? [] : activities.to_a) + comments.to_a).sort_by { |row| feed_sort_key(row) }.reverse

    @feed = merged.drop(offset).first(FEED_LIMIT)

    # A short page means there's nothing after it. A full page might be the last
    # one, in which case "Load more" fetches an empty page and then disappears —
    # cheap, and it avoids a count query on every request.
    @has_more  = @feed.size == FEED_LIMIT
    @next_page = @page + 1

    respond_to do |format|
      format.html
      format.turbo_stream
    end
  end

  def map
    # All non-archived cards across this board's lists that have coords.
    # Eager-load the list so the popup can show "in: List Name" without
    # an N+1 per marker.
    @located_cards = Card
                       .joins(:list)
                       .where(lists: { board_id: @board.id })
                       .where(archived_at: nil)
                       .with_location
                       .includes(:list)
  end

  def new
    @board = Board.new
  end

  def create
    @board = current_user.boards.new(board_params)

    if @board.save
      @board.log_activity(current_user, "created_board")
      shared = @board.invite_users(params[:emails], current_user)
      redirect_to @board, notice: creation_notice(shared)
    else
      # formats: [:html] — boards/new exists only as HTML, and a bare `render
      # :new` resolves the template against the REQUEST's formats, so a
      # turbo-stream-only Accept raised MissingTemplate (a 500 on a blank name).
      # Plain full-page form, success is a redirect, so HTML + 422 is right —
      # Turbo needs a 4xx to re-render a form.
      render :new, formats: [:html], status: :unprocessable_entity
    end
  end

  def edit
    # Renders the settings form
  end

  # Inline rename from the board header (boards/edit_title).
  def edit_title
  end

  # Trello's "Share board" dialog, loaded into the modal frame. Everyone sees the
  # member list; User#boards_to_share says who can add and remove people, and
  # admins choose roles (BoardUsersController enforces both).
  def share
    @admin = @board.admin?(current_user)
    @can_share = @board.shareable_by?(current_user)
    @memberships = @board.memberships.includes(user: { avatar_attachment: :blob })
    # Invites to emails with no account yet, listed as Invited (Trello).
    @invitations = @board.invitations.order(:created_at)
    @join_requests = @admin ? @board.join_requests.includes(user: { avatar_attachment: :blob }).order(:id) : []
  end

  def update
    if params[:inline].present?
      # The header's inline rename: answer with the title frame, from the DB
      # on failure so a rejected (blank) name is never left on screen. 200
      # either way — the form is frame-targeted, and Turbo drops a 4xx
      # turbo-stream response for those.
      if @board.update(params.require(:board).permit(:name))
        log_board_changes
      else
        flash.now[:alert] = @board.errors.full_messages.to_sentence
        @board.reload
      end

      streams = [turbo_stream.replace(helpers.dom_id(@board, :title), partial: "boards/title", locals: { board: @board })]
      streams << turbo_stream.replace("flash", partial: "shared/flash") if flash.now[:alert]
      return render turbo_stream: streams
    end

    if @board.update(board_params)
      log_board_changes

      if params.dig(:board, :remove_background) == "1" && params.dig(:board, :background).blank?
        @board.background.purge_later
      end

      return redirect_to(about_board_path(@board), status: :see_other) if params[:about].present?

      # Trello's board menu > Settings change what every tile shows, so every
      # viewer gets every list redrawn (lists/_list, as ListsController does).
      if params[:settings].present?
        broadcast_all_lists(@board)
        return redirect_to @board
      end

      # A background picked from the board menu just shows; no flash (Trello).
      if params.dig(:board, :background_preset).present?
        redirect_to @board
      else
        redirect_to @board, notice: "Board updated successfully."
      end
    else
      # Same fix and same reasoning as #create above.
      render :edit, formats: [:html], status: :unprocessable_entity
    end
  end

  # Like Trello, a board is deleted only once it's closed (Close board, then
  # Delete, from the closed board or the closed boards page). Closing is
  # reversible; this isn't, so it takes the two steps.
  def destroy
    return redirect_to board_path(@board), alert: "Close the board before deleting it." unless @board.closed?

    @board.destroy
    redirect_to root_path, notice: "Board deleted."
  end

  def switcher
    @owned_boards  = current_user.boards.open.order(:name)
    @shared_boards = current_user.shared_boards.open.order(:name)
    render layout: false
  end

  # Closed boards, newest-closed first — the one place they're listed, and the
  # route the closing flash points at so a board is never closed into nowhere.
  # Owned AND shared: a member can't close or reopen a board, but they should
  # still be able to see that one they had access to is now closed rather than
  # have it silently vanish. Only its admins get Reopen and Delete.
  def closed
    @closed_boards = current_user.all_boards.closed.order(closed_at: :desc)
    @admin_board_ids = current_user.admin_boards.closed.ids
  end

  def close
    # Already closed (a stale tab): nothing to do or log.
    unless @board.closed?
      @board.close!
      @board.log_activity(current_user, "closed_board")
    end
    redirect_to boards_path,
                notice: "\"#{@board.name}\" is closed. You can reopen it any time from Closed boards."
  end

  def reopen
    if @board.closed?
      @board.reopen!
      @board.log_activity(current_user, "reopened_board")
    end
    redirect_to board_path(@board), notice: "\"#{@board.name}\" is open again."
  end

  # Duplicate the whole board — see Board#copy_to for exactly what comes across
  # and what deliberately doesn't (labels are remapped to NEW rows on the copy;
  # favourites, archived cards and card watchers are left behind).
  #
  # Scoped through all_boards, NOT set_admin_board: anyone who can see a board may
  # take their own copy of it. Destroy/close/reopen are for admins because they
  # affect everyone else's board; copying affects nobody, and the copy belongs to
  # whoever made it.
  #
  # No broadcast: the boards index isn't a Turbo stream target, and the copy is
  # only visible to its owner and the members carried across. Redirect to the copy.
  def copy
    source = current_user.all_boards.find(params[:id])

    begin
      new_board = source.copy_to(user: current_user, name: params[:name])
    rescue ActiveRecord::RecordInvalid => e
      # copy_to's transaction already rolled back — nothing persisted. Same shape
      # as CardsController#copy and ListsController#copy: a real page and a flash,
      # never a raw 500.
      return redirect_to board_path(source),
                         alert: "Couldn't copy this board: #{e.record.errors.full_messages.to_sentence}"
    end

    new_board.log_activity(current_user, "created_board")
    redirect_to board_path(new_board), notice: "Copied to \"#{new_board.name}\"."
  end

  # Trello's board menu > About this board: the board's admins and the
  # description, edited in place (edit=1). Rendered into the
  # menu's "board_about" frame; saving lands back here (#update, about=1).
  def about
    @editing = params[:edit].present?
    render layout: false
  end

  # Trello's Export as JSON: the whole board as a download (BoardExport).
  # Any member can export, as in Trello; set_board scopes it to their boards.
  def export
    json = JSON.pretty_generate(BoardExport.new(@board).as_json)
    send_data json, type: "application/json", disposition: "attachment",
                    filename: "#{@board.name.parameterize.presence || "board"}.json"
  end

  # Trello's Leave board. Scoped to the boards the user is a MEMBER of
  # (shared_boards), so the owner's own board, or a board they aren't on, is a
  # 404: the owner can't leave. The membership's destroy takes them off the
  # board's cards and watches (BoardUser#drop_ties_to_board).
  def leave
    board = current_user.shared_boards.find(params[:id])
    membership = board.board_users.find_by!(user: current_user)
    card_ids = membership.member_card_ids
    membership.destroy
    BoardUser.broadcast_card_tiles(board, card_ids)

    redirect_to boards_path, notice: "You left #{board.name}."
  end

  # Toggle the board's favorite state. Stores the timestamp when starred
  # so we can later sort favorites by most-recently-starred. Responds with
  # turbo_stream so the star icon flips in place without a full reload.
  def toggle_favorite
    @board = current_user.all_boards.find(params[:id])
    favorite = current_user.board_favorites.find_by(board: @board)

    if favorite
      favorite.destroy
    else
      current_user.board_favorites.create!(board: @board)
    end

    # Recomputed fresh (same scope and ordering as #index) so the turbo_stream
    # response can replace the whole Starred section without a page reload.
    # Going through starred_boards_scope keeps the `.open` filter — otherwise
    # starring any board would re-render the section and resurrect a tile for a
    # closed board the user had previously favourited.
    @starred_boards = starred_boards_scope

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to board_path(@board) }
    end
  end

  # Watch / stop watching this board — receive its cards' notifications and be
  # told when a card is added, without being a member of any specific card.
  # Same shape as #toggle_favorite: find the join row, destroy it if present,
  # create it if not.
  #
  # Scoped through all_boards (not set_admin_board): any board member may
  # watch, same as favoriting — this is a personal subscription, not something
  # that affects other viewers.
  #
  # DELIBERATELY NO BOARD BROADCAST, same reasoning as CardsController#toggle_watch
  # and #toggle_favorite: watch state is per-user, and the boards index isn't a
  # Turbo Stream target anyway, so there is nothing here for another viewer to
  # see live. The response replaces only the actor's own menu item.
  def toggle_watch
    @board = current_user.all_boards.find(params[:id])
    watch = current_user.board_watchers.find_by(board: @board)

    if watch
      watch.destroy
    else
      # find_or_create_by!, not create!, so a double-submit is a no-op rather
      # than a RecordNotUnique from the unique index. When the other request's
      # row is caught by the uniqueness validation instead, that raises
      # RecordInvalid: it's watched either way.
      begin
        current_user.board_watchers.find_or_create_by!(board: @board)
      rescue ActiveRecord::RecordInvalid
        raise unless current_user.board_watchers.exists?(board: @board)
      end
    end

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(
          helpers.dom_id(@board, :watch_menu_item),
          partial: "boards/watch_menu_item",
          locals: { board: @board }
        )
      end
      format.html { redirect_to @board }
    end
  end

  private

  # After a successful update: Trello's "renamed this board (from …)" and
  # "changed description of this board". Only real changes count.
  def log_board_changes
    @board.log_activity(current_user, "renamed_board", @board.name_before_last_save) if @board.saved_change_to_name?
    @board.log_activity(current_user, "changed_board_description") if @board.saved_change_to_description?
  end

  # 1-based page for the activity feed. Anything junk, zero or negative reads as
  # page 1 — `to_i` turns "abc" and "" into 0, so one guard covers all of them.
  def feed_page
    page = params[:page].to_i
    page < 1 ? 1 : page
  end

  # Total ordering for the merged feed. created_at alone is NOT enough: rows can
  # share a timestamp (see #archive_all_cards), and Ruby's sort_by is not stable,
  # so tied rows could land in a different order on the page-1 and page-2
  # requests — which under offset paging shows up as a duplicated or missing row.
  # Adding the class name and id makes the key unique for every row, so the order
  # is fully determined and identical across requests.
  def feed_sort_key(row)
    [row.created_at, row.class.name, row.id]
  end

  # Starred section for #index and #toggle_favorite. One definition so the two
  # can't drift apart on the closed-board filter. Only boards they can still
  # open: a star left on a board they're no longer on would be a tile that 404s.
  def starred_boards_scope
    current_user.favorited_boards.where(id: current_user.open_boards.select(:id)).order("board_favorites.created_at DESC")
  end

  def broadcast_all_lists(board)
    board.lists.includes(active_cards: Card::BOARD_PAGE_INCLUDES).each do |list|
      Turbo::StreamsChannel.broadcast_replace_to(board, target: helpers.dom_id(list), partial: "lists/list",
                                                         locals: { list: list, board: board })
    end
  end

  # Opening a board you aren't on, or that doesn't exist: the same page either way,
  # with Trello's Ask to join (JoinRequestsController). Still a 404.
  def offer_to_ask
    return if current_user.all_boards.exists?(id: params[:id])

    render "join_requests/new", formats: [:html], status: :not_found
  end

  def set_board
    # Scoped to boards the user actually has access to
    @board = current_user.all_boards.find(params[:id])
  end

  # Anyone who isn't an admin of it gets a 404.
  def set_admin_board
    @board = current_user.admin_boards.find(params[:id])
  end

  def board_params
    # Allow name, avatar, and background. remove_background is handled
    # separately in #update — it's not a model attribute.
    params.require(:board).permit(:name, :avatar, :background, :background_preset, :show_complete_status, :card_covers, :description)
  end

  # Wording matches BoardUsersController#create's single-add flash
  # ("User not found. Check the email.") rather than inventing a second
  # phrasing for the same failure.
  # Board#invite_users' results: addresses with no account were invited by
  # email (Trello's Share), so name who was invited, whose invite couldn't be
  # emailed, and anything that wasn't an address at all.
  def creation_notice(shared)
    invited = shared.select { |result| result.status.in?(%i[invited reinvited]) }
    sent    = invited.select(&:emailed).map(&:email)
    unsent  = invited.reject(&:emailed).map(&:email)
    invalid = shared.select { |result| result.status == :invalid }.map(&:email)
    limited = shared.select { |result| result.status == :rate_limited }.map(&:email)
    deactivated = shared.select { |result| result.status == :deactivated }.map(&:email)

    notice = ["Board created successfully!"]
    notice << "Couldn't email the invite#{"s" if unsent.size > 1} to #{listed(unsent)}; send the board's invite link instead." if unsent.any?
    notice << "Not an email address: #{listed(invalid)}." if invalid.any?
    notice << "Not added, because their account is deactivated: #{listed(deactivated)}." if deactivated.any?
    notice << "Too many invites in the last hour to invite #{listed(limited)}; try again later." if limited.any?
    # Last, as a very long notice is cut short (#redirect_to).
    notice << "Invite#{"s" if sent.size > 1} sent to #{listed(sent)}." if sent.any?
    notice.join(" ")
  end

  def listed(emails)
    shown = emails.first(5).map { |email| email.truncate(50) }.join(", ")
    emails.size > 5 ? "#{shown} and #{emails.size - 5} more" : shown
  end
end
