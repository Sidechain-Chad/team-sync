require "test_helper"

# Archived cards keep their place in a list's position sequence, but nobody
# sees them. A position picked on screen (a drag, a shortcut, the Move and
# Copy popovers) counts only the cards on screen, so the server has to turn
# it into a place in the full sequence.
class ArchivedCardsPositionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @source = boards(:one).lists.create!(name: "Source")
    @moving = @source.cards.create!(title: "Moving")
    @list = boards(:one).lists.create!(name: "Target")
    %w[X Y].each { |title| @list.cards.create!(title: title).archive! }
    %w[A B C].each { |title| @list.cards.create!(title: title) }
    @list.cards.create!(title: "Z").archive!
    sign_in users(:one)
  end

  teardown { ActiveJob::Base.queue_adapter = @old_adapter }

  def shown(list = @list) = list.active_cards.reload.map(&:title)

  def move(card, position, list: @list)
    patch move_card_url(card), params: { card: { list_id: list.id, position: position } }, as: :json
    assert_response :success
  end

  test "a card dragged in from another list lands where it was dropped" do
    { 1 => %w[Moving A B C], 2 => %w[A Moving B C], 3 => %w[A B Moving C], 4 => %w[A B C Moving] }.each do |position, expected|
      move @moving, position
      assert_equal expected, shown, "dropped at #{position}"
      move @moving, 1, list: @source
    end
  end

  test "a card dragged within its list lands where it was dropped" do
    { 1 => %w[B A C], 2 => %w[A B C], 3 => %w[A C B] }.each do |position, expected|
      move @list.cards.find_by!(title: "B"), position
      assert_equal expected, shown, "dropped at #{position}"
      move @list.cards.find_by!(title: "B"), 2
      assert_equal %w[A B C], shown
    end
  end

  test "top and bottom are the ends of what's on screen" do
    move @moving, "bottom"
    assert_equal %w[A B C Moving], shown
    move @moving, "top"
    assert_equal %w[Moving A B C], shown
  end

  test "the Move popover's position counts only the cards on screen" do
    patch card_url(@moving), params: { card: { list_id: @list.id, position: 2 } }
    assert_equal %w[A Moving B C], shown
  end

  test "the Move popover starts on the card's place on screen" do
    get card_url(@list.cards.find_by!(title: "B")), headers: MODAL_FRAME
    assert_select "[data-move-picker-current-position-value='2']"
  end

  test "Copy card's position counts only the cards on screen" do
    post copy_card_url(@moving), params: { title: "Copied", list_id: @list.id, position: 2 }, as: :turbo_stream
    assert_equal %w[A Copied B C], shown
  end

  test "a restored card goes to the bottom of its list" do
    patch unarchive_card_url(@list.cards.find_by!(title: "X"))
    assert_equal %w[A B C X], shown
  end
end
