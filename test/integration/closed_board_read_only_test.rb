require "test_helper"

# Trello: a closed board can be looked at, but not changed until it's reopened.
class ClosedBoardReadOnlyTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  MESSAGE = "This board is closed. Reopen it to make changes."

  # What still works on a closed board: getting rid of it or bringing it back,
  # who's on it, and what only affects the person doing it.
  ALLOWED = %w[
    boards#reopen boards#close boards#destroy boards#copy boards#leave
    boards#toggle_favorite boards#toggle_watch lists#toggle_watch cards#toggle_watch
    board_users#create board_users#update board_users#destroy board_invitations#update
    board_invitations#destroy
    board_invite_links#create board_invite_links#destroy board_permissions#update
    join_requests#create join_requests#update join_requests#destroy
  ].freeze

  # Nothing to do with one board.
  ELSEWHERE = /\A(account|notifications|devise|users|rails|active_storage|action_mailbox|turbo|boards#create\z)/

  # Every route that changes something, so one added later is covered too.
  CHANGES = Rails.application.routes.routes.filter_map do |route|
    action = "#{route.defaults[:controller]}##{route.defaults[:action]}"
    next if !%w[POST PATCH PUT DELETE].include?(route.verb) || route.defaults[:controller].blank? || action.match?(ELSEWHERE)
    [route.verb, route.path.spec.to_s.delete_suffix("(.:format)"), action]
  end.freeze

  setup do
    @user  = users(:one)
    @board = Board.create!(name: "Old plans", user: @user)
    @list  = @board.lists.create!(name: "To do")
    @card  = @list.cards.create!(title: "Buy milk")
    @checklist = @card.checklists.create!(title: "Shopping")
    @item      = @checklist.checklist_items.create!(content: "Oat milk")
    @comment   = @card.comments.create!(user: @user, content: "Two litres")
    @link      = @card.links.create!(url: "https://example.com")
    @member    = User.create!(email: "closed_member@example.com", password: "password")
    @membership = @board.board_users.create!(user: @member)
    @card.attachments.attach(io: file_fixture("test.png").open, filename: "test.png", content_type: "image/png")
    sign_in @user
  end

  test "the routes that change a board are found" do
    assert_operator CHANGES.size, :>, 50
    assert_empty ALLOWED - CHANGES.map(&:last), "allowed, but no such route"
  end

  (CHANGES.reject { |_, _, action| ALLOWED.include?(action) }).each do |verb, path, action|
    test "#{verb} #{path} (#{action}) is refused on a closed board, and only there" do
      @board.close!
      assert_no_changes -> { everything } do
        request_change verb, path
      end
      assert_response :unprocessable_entity
      assert_includes response.body, MESSAGE

      @board.reopen!
      request_change verb, path
      assert_not_includes response.body, MESSAGE
    end
  end

  (CHANGES.select { |_, _, action| ALLOWED.include?(action) }).each do |verb, path, action|
    test "#{verb} #{path} (#{action}) still works on a closed board" do
      @board.close!
      request_change verb, path
      assert_not_includes response.body, MESSAGE
      assert_not_equal MESSAGE, flash[:alert]
    end
  end

  test "a page that isn't live goes back to the board and says why" do
    @board.close!
    patch update_title_card_path(@card), params: { card: { title: "Changed" } }

    assert_redirected_to board_path(@board)
    assert_equal MESSAGE, flash[:alert]
    assert_equal "Buy milk", @card.reload.title
  end

  # The page believes a move is saved when the answer is a success, and going
  # back to the board would be one.
  test "a card moved in an old tab is told it wasn't saved" do
    @board.close!
    patch move_card_path(@card), params: { card: { list_id: @list.id, position: 1 } }.to_json,
      headers: { "Content-Type" => "application/json", "Accept" => "text/html, application/xhtml+xml", "X-Requested-With" => "XMLHttpRequest" }

    assert_response :unprocessable_entity
    assert_includes response.body, MESSAGE
  end

  test "naming an open board as well doesn't get round it" do
    @board.close!
    patch update_title_card_path(@card, board_id: boards(:one).id), params: { card: { title: "Changed" } }, as: :turbo_stream

    assert_response :unprocessable_entity
    assert_equal "Buy milk", @card.reload.title
  end

  # These two are found by their own id, whatever card the address names.
  test "going through a card on an open board doesn't get round it either" do
    elsewhere = lists(:one).cards.create!(title: "Open")
    @board.close!

    delete card_comment_path(elsewhere, @comment), as: :turbo_stream
    assert_response :unprocessable_entity
    assert Comment.exists?(@comment.id)

    delete card_checklist_checklist_item_path(elsewhere, @checklist, @item), as: :turbo_stream
    assert_response :unprocessable_entity
    assert ChecklistItem.exists?(@item.id)
  end

  test "someone else's closed board is still a 404" do
    @board.close!
    sign_out @user
    sign_in User.create!(email: "closed_outsider@example.com", password: "password")

    patch update_title_card_path(@card), params: { card: { title: "Changed" } }, as: :turbo_stream
    assert_response :not_found
  end

  test "signed out, it asks for signing in" do
    @board.close!
    sign_out @user

    patch update_title_card_path(@card), params: { card: { title: "Changed" } }
    assert_redirected_to new_user_session_path
  end

  # --- the pages leave out what would be refused ---

  EDITORS = /#(edit|edit_title|edit_description|new|quick_edit|move_position|move_cards|templates)\z/

  # Each with the frame it's loaded into, if any.
  {
    "the board"                => [-> { board_path(@board) }],
    "a card"                   => [-> { card_path(@card) }, "modal"],
    "a card not complete"      => [-> { card_path(@plain) }, "modal"],
    "an archived card"         => [-> { card_path(@archived) }, "modal"],
    "the board's labels"       => [-> { board_labels_path(@board) }, "board_labels"],
    "about the board"          => [-> { about_board_path(@board) }, "board_about"],
    "the archived items panel" => [-> { archive_board_path(@board) }, "board_panel"],
    "the archived items page"  => [-> { archive_board_path(@board) }],
    "the board's details"      => [-> { edit_board_path(@board) }]
  }.each do |name, (path, frame)|
    test "#{name} offers changes on an open board, and none on a closed one" do
      fill_in_everything
      get instance_exec(&path), headers: { "Turbo-Frame" => frame }.compact
      assert_response :success
      assert_not_empty offered, "this page offers no changes, so there's nothing to check"

      @board.close!
      get instance_exec(&path), headers: { "Turbo-Frame" => frame }.compact
      assert_response :success
      assert_empty offered
    end
  end

  test "a closed board still shows everything on it" do
    fill_in_everything
    @board.close!

    get card_path(@card), headers: { "Turbo-Frame" => "modal" }
    ["To do", "Buy milk", "From the corner shop", "Shopping", "Oat milk", "Two litres", "The Corner Shop", "test.png", "example.com", "Dairy"].each do |text|
      assert_includes response.body, text
    end

    get board_path(@board)
    assert_select "body", /can't be changed until it's reopened/
  end

  test "a closed board can still be watched, starred, copied, shared, closed for good or reopened" do
    @board.close!
    get board_path(@board)

    [reopen_board_path(@board), toggle_favorite_board_path(@board), toggle_watch_board_path(@board), copy_board_path(@board)].each do |path|
      assert_select "form[action=?], a[data-turbo-method][href=?]", path, path
    end
    assert_select "a[href=?][data-turbo-method=delete]", board_path(@board)
    assert_select "a[href=?]", share_board_path(@board)
  end

  # Someone looking at it when it's reopened gets everyone's new lists and cards,
  # which are placed before these.
  test "a closed board keeps the places new lists and cards arrive at, empty" do
    @board.close!
    get board_path(@board)

    ["#board_lists > #new_list_form", "#list_#{@list.id}_cards > #list_#{@list.id}_new_card"].each do |place|
      assert_select place, 1
      assert_select "#{place} *", 0
    end
  end

  private

  def fill_in_everything
    label = @board.labels.first.tap { |l| l.update!(name: "Dairy") }
    @card.labels << label
    @card.members << @member
    @card.update!(description: "<p>From the corner shop</p>", due_date: 2.days.from_now, completed: true,
                  latitude: 51.5, longitude: -0.1, location_name: "The Corner Shop")
    @item.update!(completed: true)
    @comment.reactions.create!(user: @member, emoji: CommentReaction::EMOJI.first)
    @board.update!(description: "Everything we need")
    @plain    = @list.cards.create!(title: "Call the plumber")
    @archived = @list.cards.create!(title: "Old one", archived_at: Time.current)
    @board.lists.create!(name: "Old list").archive!
  end

  # What this page would send, or open to edit, that a closed board refuses.
  def offered
    page = Nokogiri::HTML5(response.body)
    changes = page.css("form").map { |form| [form["action"], form.at_css("input[name=_method]")&.[]("value") || form["method"] || "get"] } +
              page.css("a[data-turbo-method]").map { |link| [link["href"], link["data-turbo-method"]] }
    editors = page.css("a[href^='/'], turbo-frame[src]").map { |link| [link["href"] || link["src"], "get"] }

    refused = CHANGES.map(&:last) - ALLOWED
    (changes + editors).filter_map do |path, verb|
      route = Rails.application.routes.recognize_path(path, method: verb)
      action = "#{route[:controller]}##{route[:action]}"
      # The members are on the details page, so its link stays.
      next if action == "boards#edit" && path.end_with?("#members")
      next "about, to edit" if path.end_with?("edit=1")
      action if refused.include?(action) || (action.match?(EDITORS) && action != "boards#new")
    rescue ActionController::RoutingError
      nil # a file, or another site
    end
  end

  def request_change(verb, path)
    ids = { "board_id" => @board.id, "list_id" => @list.id, "card_id" => @card.to_param, "comment_id" => @comment.id,
            "checklist_id" => @checklist.id, "user_id" => @member.id, "label_id" => @board.labels.first.id }
    record = { "boards" => @board, "lists" => @list, "cards" => @card, "board_users" => @membership,
               "labels" => @board.labels.first, "comments" => @comment, "checklists" => @checklist,
               "checklist_items" => @item, "links" => @link, "attachments" => @card.attachments.first }
    filled = path.gsub(/:(\w+)/) do
      next ids.fetch($1) unless $1 == "id"
      record[$`[%r{(\w+)/\z}, 1]]&.to_param || 0
    end
    form = { card: { title: "Changed", description: "Changed" }, file: fixture_file_upload("test.png", "image/png") }
    # This one takes its board from the form.
    form[:board_id] = @board.id if path == "/lists"
    process verb.downcase, filled, params: form, as: :turbo_stream
  end

  def everything
    [Board, List, Card, Label, CardLabel, CardMember, Comment, CommentReaction, Checklist, ChecklistItem, CardLink, Activity]
      .map { |model| model.order(:id).map(&:attributes) } << ActiveStorage::Attachment.count
  end
end
