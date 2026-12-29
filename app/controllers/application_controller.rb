class ApplicationController < ActionController::Base
  include ClosedBoards

  # The boards home page's Recently viewed and the search dropdown's Recent
  # boards (the top nav renders on every page), both like Trello's.
  helper_method :recently_viewed_boards

  # A notice waits for the next page in the session cookie, which holds about 2 KB
  # once encrypted, other things included. Many name a board, a list or an email
  # address, which can be any length, so a very long one is cut short: to 130
  # characters, as each can take six bytes.
  def redirect_to(options = {}, response_options = {})
    messages = response_options.slice(:notice, :alert).compact
    messages.transform_values! { |message| message.to_json.bytesize > 800 ? message.truncate(130) : message }
    super(options, response_options.merge(messages))
  end

  private

  # The demo logins are published in the README, so one visitor must not be able
  # to lock out everyone after them.
  def protect_demo_account
    return unless current_user.demo?

    redirect_to account_settings_path, status: :see_other,
      alert: "This is a shared demo account, so its email and password can't be changed and it can't be closed."
  end

  # Resolves the session's id list to real boards the user still has access
  # to, in session order. Ids for boards since deleted or un-shared are
  # dropped silently, and the pruned list is written back to the session.
  #
  # `open_boards`, not `all_boards`: a board the user closed is usually one they
  # just visited, so it would otherwise sit at the top of Recently viewed —
  # the most visible possible place for a board that's supposed to be hidden.
  # Its id is pruned from the session here too, so it doesn't linger.
  def recently_viewed_boards
    return @recently_viewed_boards if defined?(@recently_viewed_boards)

    ids = session[:recent_board_ids] || []
    return @recently_viewed_boards = [] if ids.empty?

    # Covers are drawn for every one (board_tile_url reads both attachments),
    # so they're preloaded: a fixed cost however many boards are listed.
    boards_by_id = current_user.open_boards.where(id: ids)
                               .includes(avatar_attachment: :blob, background_attachment: :blob)
                               .index_by(&:id)
    ordered = ids.filter_map { |id| boards_by_id[id] }

    session[:recent_board_ids] = ordered.map(&:id)
    @recently_viewed_boards = ordered
  end
end
