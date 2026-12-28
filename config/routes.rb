Rails.application.routes.draw do
  # Trello's comment reactions (toggle one emoji for the signed-in user).
  resources :comments, only: [] do
    resources :reactions, only: [:create], controller: "comment_reactions"
  end
  # 1. Standard Devise routes for Users
  devise_for :users, controllers: { registrations: "users/registrations" }

  # 2. Root path (Home page)
  root 'boards#index'
  get "planner"        => "planner#index",  as: :planner
  get "planner/panel"  => "planner#panel",  as: :planner_panel
  get "planner/map"    => "planner#map",    as: :planner_map
  get "switch_boards"  => "boards#switcher", as: :switch_boards
  # Trello's Advanced search page, and the top-nav quick search dropdown's frame.
  get "search"         => "search#index",   as: :search
  get "search/quick"   => "search#quick",   as: :quick_search

  # Help centre — public (see HelpController). :slug, not :id: articles are
  # markdown files named by slug, not database rows.
  get "help"        => "help#index", as: :help_index
  get "help/:slug"  => "help#show",  as: :help_article

  resources :notifications, only: [:index] do
    member do
      get :read
      # Trello's per-notification dot: mark one read or unread.
      patch :toggle_read
    end
    collection do
      patch :read_all
    end
  end

  # Personal Settings (account dropdown). Root redirects to profile so
  # linking bare "/account" (e.g. from a bookmark) lands somewhere real.
  get   "account",            to: redirect("/account/profile")
  get   "account/profile",    to: "account#profile",        as: :account_profile
  patch "account/profile",    to: "account#update_profile"
  get   "account/activity",   to: "account#activity",       as: :account_activity
  get   "account/cards",      to: "account#cards",          as: :account_cards
  get   "account/settings",   to: "account#settings",       as: :account_settings
  patch "account/settings",   to: "account#update_settings"
  patch "account/deactivate", to: "account#deactivate",     as: :account_deactivate
  # Its own endpoint rather than a field on account/settings: the switcher lives
  # in the top-nav account menu, so it is reachable from every page in the app,
  # and it saves one attribute via fetch without rendering anything.
  patch "account/theme",      to: "account#update_theme",   as: :account_theme
  # Trello's board Labels panel button for colorblind friendly mode.
  patch "account/colorblind", to: "account#update_colorblind", as: :account_colorblind
  patch  "account/avatar",    to: "account#update_avatar",  as: :account_avatar
  delete "account/avatar",    to: "account#destroy_avatar"

  # 3. Health check (Standard Rails 7.1+)
  get "up" => "rails/health#show", as: :rails_health_check

  # Database-backed health check for Render's healthCheckPath — /up above
  # never touches the database, which is why it stayed green through 23
  # deploys that all 500'd. See HealthController.
  get "healthz" => "health#show", as: :health_check

  # --- APP RESOURCES ---

  # Joining a board from Trello-style invites: the emailed invite
  # (BoardInvitation#token) and the board's invite link (Board#invite_token).
  # Signed out, both send you to sign up or in first, then back here.
  get "invitations/:token", to: "invitations#accept", as: :accept_invitation
  get "join/:token", to: "invitations#join", as: :join_board

  resources :boards do
    resources :lists, only: [:create, :update, :destroy]
    # update: change someone's role (admin or member).
    resources :board_users, only: [:create, :update, :destroy]
    # Share board: change a pending invite's role or cancel it; create, replace or
    # delete the invite link.
    resources :board_invitations, only: [:update, :destroy]
    resource :invite_link, only: [:create, :destroy], controller: "board_invite_links"
    # Trello's Join requests: create asks; in Share, update adds them to the board
    # and destroy declines.
    resources :join_requests, only: [:create, :update, :destroy]
    # Whether members can add and remove people, or only admins.
    resource :permissions, only: [:update], controller: "board_permissions"
    # index: Trello's board menu > Labels panel (lazy frame "board_labels").
    resources :labels, only: [:index, :new, :create, :edit, :update, :destroy]

    # #closed lists the user's closed boards. On the collection, not a member,
    # and declared BEFORE the member routes so /boards/closed can't be swallowed
    # by the :id segment of resources' own show route.
    collection do
      get :closed
    end

    member do
      get :archive
      get :activity
      get :map
      # Trello-style header: inline rename of the board name, and the Share
      # dialog (loads into the modal frame).
      get :edit_title
      get :share
      # Trello's board menu > About this board (lazy frame "board_about").
      get :about
      # Trello's Print, export, and share > Export as JSON.
      get :export
      patch :toggle_favorite
      # Per-board subscription, widening Card#subscribers for every card on the
      # board. Named like cards#toggle_watch, the closest precedent — same
      # shape: one join row, created or destroyed.
      patch :toggle_watch
      # Close/reopen the whole board. NOT named :archive — that member route
      # already exists above and means "show this board's archived CARDS".
      patch :close
      patch :reopen
      # Duplicate the whole board. POST (it creates), and available to anyone with
      # access to the source, not just its owner — see BoardsController#copy.
      post  :copy
      # Trello's Leave board: a member takes themselves off (never the owner).
      delete :leave
    end
  end

  # Cancel routes for the inline label edit/create forms.
  get "cards/:card_id/labels/:label_id/cancel_edit", to: "labels#cancel_edit", as: :label_row_cancel
  get "cards/:card_id/labels/cancel_new",            to: "labels#cancel_new",  as: :new_label_cancel

  # Lists
  resources :lists do
    member do
      patch :move
      patch :sort
      patch :archive_all_cards
      patch :move_all_cards
      # Trello archives lists (restored from Archived items) rather than deleting.
      patch :archive
      patch :unarchive
      get   :move_cards # the target-list picker for move_all_cards (lazy frame)
      get   :move_position # the position picker for the menu's Move list (lazy frame)
      get   :templates     # the board's card templates, for Create from template (lazy frame)
      # Trello's list Watch: the per-user button (lazy frame) and its toggle.
      get   :watch_status
      patch :toggle_watch
      post  :copy
    end
    resources :cards, only: [:new, :create]
  end

  # Cards (Top level access)
  resources :cards, only: [:edit, :update, :destroy, :show] do
    resources :members, only: [:create, :destroy], controller: 'card_members', param: :user_id
    resources :comments, only: [:create, :edit, :update, :destroy]
    resources :labels, only: [:create, :destroy], controller: 'card_labels', param: :label_id
    
    # edit/update: Trello-style inline rename of a checklist title and inline
    # edit of an item's text (checklists/edit, checklist_items/edit).
    resources :checklists, only: [:create, :edit, :update, :destroy] do
      resources :checklist_items, only: [:create, :edit, :update, :destroy] do
        # Trello's "Convert to card".
        member { post :convert }
      end
    end
    # Trello's link attachments.
    resources :links, only: [:create, :destroy], controller: "card_links"
    # update: Trello's attachment Edit (rename the file).
    resources :attachments, only: [:create, :update, :destroy] do
      # Trello: Make cover / Remove cover on an image attachment.
      member do
        patch :make_cover
        patch :remove_cover
      end
    end

    member do
      patch :move
      post  :copy
      get   :edit_description
      patch :update_description
      get   :edit_title
      patch :update_title
      get   :quick_edit
      patch :cover
      patch :toggle_template # Trello's Make template / Remove template
      patch :archive
      patch :unarchive
      patch :toggle_complete
      # Per-user card subscription. Named like boards#toggle_favorite, the
      # closest precedent — same shape: one join row, created or destroyed.
      patch :toggle_watch
    end
  end
end
