require "test_helper"

class LabelsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @board = boards(:one)
    @card = cards(:one) # belongs to @board; label views need card_id in context
    @label = labels(:one)
    sign_in @user
  end

  test "should create label on own board" do
    assert_difference('Label.count', 1) do
      post board_labels_url(@board), params: { label: { color: "red" }, card_id: @card.id }, as: :turbo_stream
    end
    assert_response :success
  end

  # `new_label_row` IS a turbo-frame (cards/show.html.erb wraps the "Create a new
  # label" trigger in one; labels/cancel_new.html.erb puts it back). `replace`
  # swapped the frame itself out for a bare <a>, and since that link carries
  # data-turbo-frame="new_label_row" the next click had no frame to target and
  # fell back to a full-page visit to a frame-only template — card modal and board
  # gone. Same bug as the add-a-card trigger; see FrameReplaceTargetsTest.
  test "create updates the new-label trigger frame instead of replacing the frame" do
    post board_labels_url(@board), params: { label: { color: "red" }, card_id: @card.id }, as: :turbo_stream

    assert_response :success
    assert_match %r{<turbo-stream action="update" target="new_label_row">}, response.body
    assert_no_match %r{<turbo-stream action="replace" target="new_label_row">}, response.body
    assert_match "Create a new label", response.body
  end

  test "should not create label on a board the user has no access to" do
    other_board = boards(:two)

    assert_no_difference('Label.count') do
      post board_labels_url(other_board), params: { label: { color: "red" }, card_id: @card.id }, as: :turbo_stream
    end
    assert_response :not_found
  end

  test "should not update a label on a board the user has no access to" do
    other_board = boards(:two)
    other_label = other_board.labels.create!(color: "orange")

    patch board_label_url(other_board, other_label), params: { label: { color: "black" }, card_id: @card.id }, as: :turbo_stream

    assert_response :not_found
    assert_equal "orange", other_label.reload.color
  end

  test "should not destroy a label on a board the user has no access to" do
    other_board = boards(:two)
    other_label = other_board.labels.create!(color: "orange")

    assert_no_difference('Label.count') do
      delete board_label_url(other_board, other_label), as: :turbo_stream
    end
    assert_response :not_found
  end

  test "should not leak a foreign card via an injected card_id param on create" do
    foreign_card = cards(:two) # belongs to boards(:two), owned by users(:two)

    post board_labels_url(@board), params: { label: { color: "red" }, card_id: foreign_card.id }, as: :turbo_stream

    assert_response :not_found
  end

  test "should not destroy a label id that belongs to a different board than the one in the path" do
    # Path board is accessible, but the label id belongs to another board —
    # set_label chains off @board.labels, so this should 404 rather than
    # destroying a foreign board's label.
    foreign_label = boards(:two).labels.create!(color: "orange")

    assert_no_difference('Label.count') do
      delete board_label_url(@board, foreign_label), as: :turbo_stream
    end
    assert_response :not_found
  end

  test "label update broadcast query count stays flat as card count grows" do
    small = count_queries_for_label_update(cards_with_label: 5)
    large = count_queries_for_label_update(cards_with_label: 10)

    # 16, not 15: one more, however many cards, asks whether the board is closed
    # (ClosedBoards).
    assert_operator small, :<=, 16
    assert_equal small, large, "query count must not grow with card count (N+1 regression)"
  end

  test "label destroy broadcast query count stays flat as card count grows" do
    small = count_queries_for_label_destroy(card_count: 5)
    large = count_queries_for_label_destroy(card_count: 10)

    assert_operator small, :<=, 15
    assert_equal small, large, "query count must not grow with card count (N+1 regression)"
  end

  # A form inside a form is dropped by the browser's parser, so the label
  # form's Delete button used to belong to the edit form (PATCH): clicking it,
  # after the confirm, saved the label instead of deleting it. In the card's
  # picker and in the board's Labels panel alike.
  test "the label edit form's Delete is its own form, not nested in the edit form" do
    [{ card_id: @card.id }, { from: "board" }].each do |context|
      get edit_board_label_url(@board, @label, **context)

      methods = css_select("form").map { |form| form.css("input[name=_method]").map { |i| i["value"] } }
      assert methods.all? { |m| m.size <= 1 }, "a form carries two _method inputs (a nested form): #{methods.inspect}"
      assert_includes methods, ["delete"], "no form of its own for Delete"
    end
  end

  # --- Trello's board menu > Labels panel (2026-12-21) ---

  test "the board's Labels panel lists every label with an edit link, Create, and the colorblind switch" do
    get board_labels_url(@board)

    assert_response :success
    assert_select "turbo-frame#board_labels" do
      assert_select "input[placeholder=?]", "Search labels…"
      @board.labels.each do |label|
        assert_select "a[href=?]", edit_board_label_path(@board, label, from: "board")
      end
      assert_select "a[href=?]", new_board_label_path(@board, from: "board"), text: "Create a new label"
      assert_select "form[action=?] button", account_colorblind_path, text: "Enable colorblind friendly mode"
    end
  end

  test "the panel's edit form stays in the panel and Cancel goes back to it" do
    get edit_board_label_url(@board, @label, from: "board")

    assert_response :success
    assert_select "turbo-frame#board_labels form[action=?]", board_label_path(@board, @label)
    assert_select "input[type=hidden][name=from][value=board]"
    assert_select "a[href=?]", board_labels_path(@board), text: "Cancel"
  end

  test "saving from the panel updates the label, re-broadcasts its cards, and shows the panel again" do
    @card.labels << @label unless @card.labels.include?(@label)

    assert_turbo_stream_broadcasts(@board) do
      patch board_label_url(@board, @label), params: { from: "board", label: { name: "Shipped", color: "green" } }
    end

    assert_redirected_to board_labels_path(@board)
    assert_equal "Shipped", @label.reload.name
  end

  test "creating and deleting from the panel show the panel again" do
    assert_difference("Label.count", 1) do
      post board_labels_url(@board), params: { from: "board", label: { name: "New one", color: "sky" } }
    end
    assert_redirected_to board_labels_path(@board)

    created = @board.labels.find_by!(name: "New one")
    assert_difference("Label.count", -1) do
      delete board_label_url(@board, created), params: { from: "board" }
    end
    assert_redirected_to board_labels_path(@board)
  end

  test "another board's Labels panel is a 404" do
    get board_labels_url(boards(:two))
    assert_response :not_found
  end

  test "the board menu has a Labels screen that loads the panel lazily" do
    get board_url(@board)
    assert_select "button[data-menu-screens-screen-param=labels]", text: /Labels/
    assert_select "turbo-frame#board_labels[src=?][loading=lazy]", board_labels_path(@board)
  end

  private

  def count_queries_for_label_update(cards_with_label:)
    user = User.create!(email: "label_update_perf#{cards_with_label}@example.com", password: "password")
    sign_in user

    board = user.boards.create!(name: "Label Update Perf Board #{cards_with_label}")
    list = board.lists.create!(name: "List", position: 1)
    label = board.labels.create!(color: "red")

    cards = Array.new(cards_with_label) do |i|
      card = list.cards.create!(title: "Card #{i}")
      card.labels << label
      card
    end

    result = count_queries do
      patch board_label_url(board, label),
            params: { label: { color: "blue" }, card_id: cards.first.id },
            as: :turbo_stream
    end
    assert_response :success
    sign_out user
    result
  end

  def count_queries_for_label_destroy(card_count:)
    user = User.create!(email: "label_destroy_perf#{card_count}@example.com", password: "password")
    sign_in user

    board = user.boards.create!(name: "Label Destroy Perf Board #{card_count}")
    list = board.lists.create!(name: "List", position: 1)
    label = board.labels.create!(color: "red")

    card_count.times do |i|
      card = list.cards.create!(title: "Card #{i}")
      card.labels << label
    end

    result = count_queries do
      delete board_label_url(board, label), as: :turbo_stream
    end
    assert_response :success
    sign_out user
    result
  end
end
