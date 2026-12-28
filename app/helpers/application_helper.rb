module ApplicationHelper
  # The browser's own bar around the page, matched to the nav bar. A <meta> tag
  # can't read a CSS token, so this copies --color-nav-bg (dark in both themes),
  # as public/manifest.json does. PwaTest checks they agree.
  BROWSER_BAR_COLOUR = "#2A211C".freeze

  # True on the board canvas: BoardsController#show, and a card URL opened
  # directly, which CardsController#show answers with the same board page
  # (card modal on top, Trello-style). Use this rather than checking
  # controller_name/action_name, which would miss the second case, and take in
  # boards#show for a board you aren't on (join_requests/new).
  def board_page?
    @board_page.present? # BoardPage#prepare_board_page
  end

  # The value for <html data-theme="...">, resolved SERVER-SIDE so the correct
  # theme is in the first byte of the response. Doing this in JS instead is the
  # classic dark-mode flash: the browser paints the light palette, then a script
  # swaps it.
  #
  # Unauthenticated pages (Devise sign-in, password reset) get "light". They
  # have no stored preference to read, and light/dark are the only two options
  # now that "Match system" is gone — light is the safe, non-surprising default.
  #
  # Falls back to "light" rather than trusting the column blindly: the value is
  # interpolated into an HTML attribute, and while User validates it on the way
  # in, a row written by a console, a fixture, or a future migration would not
  # have gone through that validation. Two checks, because the cost is one
  # `include?`.
  def current_theme
    return "light" unless user_signed_in?

    theme = current_user.theme
    User::THEMES.include?(theme) ? theme : "light"
  end
end
