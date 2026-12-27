class AccountController < ApplicationController
  before_action :authenticate_user!
  before_action :protect_demo_account, only: [:deactivate]
  before_action :stash_return_to, only: [:profile, :activity, :cards, :settings]

  def profile
  end

  def update_profile
    current_user.assign_attributes(profile_params)

    if current_user.save(context: :profile_update)
      # Turbo Drive requires a 200 response to a form submission to be a
      # redirect (a bare `render` throws "Form responses must redirect to
      # another location") — the shared flash partial renders :notice now,
      # so the confirmation just rides the normal flash instead of a
      # query param.
      redirect_to account_profile_path, notice: "Profile updated."
    else
      # `formats: [:html]` is load-bearing, not decoration: a bare `render
      # :profile` looks the template up in the REQUEST's formats, and
      # account/profile exists only as HTML — so a turbo-stream-only Accept
      # found nothing and raised MissingTemplate, i.e. a 500 on an ordinary
      # validation failure. This is a plain full-page form (success is a
      # redirect, there's no frame to update), so HTML is the only sensible
      # response and 422 stays: Turbo needs a 4xx to re-render a form.
      render :profile, formats: [:html], status: :unprocessable_entity
    end
  end

  # Activities are historical (kept even after board access is lost — see
  # User#activities `dependent: :nullify`), but a card's board can be left,
  # deleted, or otherwise fall out of reach after the activity happened.
  # Scoping to `current_user.open_cards` (the accessible-card check every other
  # card read in the app uses, minus closed boards) keeps this feed from linking
  # a card the user would 404 on if they clicked through, and from surfacing
  # cards on a board they've closed.
  #
  # Like Trello's, the feed also carries the user's own comments (merged at
  # read time, the same way BoardsController#activity does it) and pages back
  # with "Load more" instead of stopping at 50.
  FEED_LIMIT = 50

  def activity
    page = [params[:page].to_i, 1].max
    offset = (page - 1) * FEED_LIMIT
    depth = offset + FEED_LIMIT
    card_ids = current_user.open_cards.select(:id)

    # Every row renders current_user's own avatar and name. Rows loaded through
    # current_user.activities / .comments get `user` set to that same object by
    # Rails' automatic inverse, so that costs no query per row; only the
    # card → list → board chain needs preloading.
    # `id: :desc` breaks created_at ties so pages can't overlap or skip.
    # Your card events on cards you can still open, plus your board events
    # (Trello's "added <list> to this board", ...) on boards you can still open.
    activities = current_user.activities
                             .where(card_id: card_ids)
                             .or(current_user.activities.where(card_id: nil, board_id: current_user.open_boards.select(:id)))
                             .includes(:board, card: { list: :board })
                             .order(created_at: :desc, id: :desc).limit(depth)
    comments = current_user.comments.where(card_id: card_ids)
                           .includes(card: { list: :board })
                           .order(created_at: :desc, id: :desc).limit(depth)

    merged = (activities.to_a + comments.to_a).sort_by { |row| [row.created_at, row.class.name, row.id] }.reverse
    @feed = merged.drop(offset).first(FEED_LIMIT)

    # A short page means there's nothing after it (see BoardsController#activity).
    @has_more = @feed.size == FEED_LIMIT
    @next_page = page + 1

    respond_to do |format|
      format.html
      format.turbo_stream
    end
  end

  def cards
    # Trello's two sorts. Anything else (including the retired "updated")
    # falls back to due date, Trello's default.
    @sort = params[:sort] == "board" ? "board" : "due"

    # assigned_cards is every card this user is a member of; intersecting
    # with open_cards drops any assignment left over from a board they no
    # longer have access to (e.g. removed as a member without the
    # assignment itself being cleaned up), and any on a closed board.
    scope = current_user.assigned_cards
                         .active
                         .where(id: current_user.open_cards.select(:id))
                         .includes(:labels, list: :board)

    # "By board" is where the card sits: board name, then the list's place on
    # the board, then the card's place in the list. Trello's due-date sort uses
    # that same order to break ties and for undated cards, and (unlike the old
    # sort here) does not push completed cards to the end. due_date ASC sorts
    # NULLs last in Postgres; boards.id settles two boards with the same name.
    board_order = "boards.name ASC, boards.id ASC, lists.position ASC, cards.position ASC, cards.id ASC"
    scope = scope.joins(list: :board)
    @cards = if @sort == "board"
               scope.order(Arel.sql(board_order))
             else
               scope.order(Arel.sql("cards.due_date ASC, #{board_order}"))
             end
  end

  def settings
  end

  # Unchecked boxes don't submit, so each key is derived explicitly rather
  # than trusting param presence — that's what makes "unchecked" reliably
  # persist as `false` instead of silently leaving the previous value.
  def update_settings
    prefs = Notification::PREFERENCE_TYPES.keys.index_with do |type|
      params.dig(:user, :notification_preferences, type) == "1"
    end
    # Trello's Accessibility switches ride the same form, so the same rule holds:
    # an unchecked switch submits nothing and saves as off.
    current_user.update(
      notification_preferences: prefs,
      keyboard_shortcuts: params.dig(:user, :keyboard_shortcuts) == "1",
      colorblind: params.dig(:user, :colorblind) == "1"
    )

    respond_to do |format|
      # Like Trello's, the page saves on every change (settings_form_controller.js),
      # so a Turbo save answers in place: a redirect would reload the page and
      # throw away the scroll position under the box just clicked.
      format.turbo_stream do
        flash.now[:notice] = "Settings saved."
        render turbo_stream: turbo_stream.replace("flash", partial: "shared/flash")
      end
      format.html { redirect_to account_settings_path, notice: "Settings saved." }
    end
  end

  # Appearance. Called by theme_controller.js via fetch, from the account menu
  # in the top nav — so from any page in the app.
  #
  # Renders NOTHING on success. The client already applied the theme to <html>
  # before this request went out, so there is no markup to send back; :no_content
  # is the honest status and it also means this can never accidentally become a
  # Turbo navigation that discards an open modal.
  #
  # An invalid theme is a 422, not a silent no-op: the only way to send one is a
  # hand-crafted request or a bug in the switcher, and both deserve to be loud.
  # The allowlist itself lives on the model (User::THEMES) because the value ends
  # up in an HTML attribute.
  def update_theme
    if current_user.update(theme: params[:theme])
      head :no_content
    else
      render json: { errors: current_user.errors[:theme] }, status: :unprocessable_entity
    end
  end

  # Colorblind friendly mode on its own, for the button in the board menu's
  # Labels panel (Trello has it there as well as in Settings). The button
  # applies it to <html> before this goes out (colorblind_toggle_controller.js),
  # so there's nothing to render.
  def update_colorblind
    current_user.update!(colorblind: params[:colorblind] == "1")
    head :no_content
  end

  # Deliberately a plain `save` (no :profile_update context) — that context
  # requires a non-blank name, which the demo user (and anyone else who's
  # never set one) doesn't have. Riding that context here would make an
  # avatar-only upload fail for them on an unrelated validation.
  def update_avatar
    current_user.avatar.attach(avatar_params[:avatar])

    if current_user.save
      redirect_to account_profile_path, notice: "Photo updated."
    else
      current_user.avatar.purge
      redirect_to account_profile_path, alert: current_user.errors[:avatar].first
    end
  end

  def destroy_avatar
    if current_user.avatar.attached?
      current_user.avatar.purge_later
      redirect_to account_profile_path, notice: "Photo removed."
    else
      redirect_to account_profile_path
    end
  end

  def deactivate
    current_user.deactivate!
    flash[:alert] = "Your account has been deactivated. You won't be able to sign back in."
    sign_out current_user
    redirect_to new_user_session_path
  end

  private

  def profile_params
    params.require(:user).permit(:name)
  end

  def avatar_params
    params.require(:user).permit(:avatar)
  end

  # Remembers where to send the ✕ button. Only stashes on entry: a referer
  # that's itself an /account/* path means the user is just moving between
  # tabs, so the ORIGINAL entry point (a board, most likely) is left alone
  # rather than getting overwritten with the previous account page. Only a
  # same-host referer is trusted — an external one is rejected so the ✕
  # can never be turned into an open redirect.
  def stash_return_to
    referer = request.referer
    return if referer.blank?

    begin
      uri = URI.parse(referer)
    rescue URI::InvalidURIError
      return
    end

    return if uri.host != request.host
    return if uri.path.start_with?("/account")

    session[:account_return_to] = uri.query.present? ? "#{uri.path}?#{uri.query}" : uri.path
  end
end
