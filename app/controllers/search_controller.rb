class SearchController < ApplicationController
  before_action :authenticate_user!

  # Trello's Advanced search page. Cards come from CardSearch (plain words plus
  # Trello's operators); the sidebar's chips add and remove operators in the
  # query (SearchHelper). Boards are listed too, like Trello, until an operator
  # is in play: then it's card results only.
  #
  # open_boards / open_cards throughout, not all_*: a closed board must not be
  # findable by name, and neither must its cards. Searching is exactly how a
  # hidden board would otherwise leak straight back into view.
  def index
    # "Find a board" submits the operator to add on its own (a select can't
    # edit the query in place); fold it in and land on the canonical URL.
    if params[:add].present?
      return redirect_to search_path(q: [params[:q].to_s.strip, params[:add].to_s.strip].reject(&:blank?).join(" "))
    end

    @query = params[:q].to_s.strip
    @search = CardSearch.new(current_user, @query)
    return if @search.blank?

    @cards = @search.cards(limit: 100)
    @boards = if @search.operators? || @search.text.blank?
                Board.none
              else
                Board.search_for(@search.text).where(id: current_user.open_boards.select(:id)).limit(8)
              end
  end

  # The top-nav dropdown, inside <turbo-frame id="search_results"> (swapped in
  # by search_controller.js as you type). Empty → Recent boards, which like
  # Trello's are the boards you last viewed (falling back to recently updated
  # ones in a new session); otherwise boards and cards matching the query.
  def quick
    @query = params[:q].to_s.strip

    if @query.blank?
      @recent_boards = helpers.search_recent_boards
    else
      search = CardSearch.new(current_user, @query)
      @boards = if search.operators? || search.text.blank?
                  Board.none
                else
                  Board.search_for(search.text).where(id: current_user.open_boards.select(:id)).limit(4)
                end
      @cards = search.cards(limit: 10)
    end

    render layout: false
  end
end
