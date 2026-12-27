require "test_helper"

# Trello's checklist item "Convert to card": the item becomes a card at the
# bottom of the same list, and leaves the checklist.
class ConvertChecklistItemTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @card = cards(:one)
    @checklist = @card.checklists.create!(title: "Steps")
    @item = @checklist.checklist_items.create!(content: "Book the photographer")
    sign_in users(:one)
    get board_path(boards(:one)) # establish the session before any 404
  end

  test "converts the item into a card in the same list" do
    post convert_card_checklist_checklist_item_path(@card, @checklist, @item), as: :turbo_stream

    assert_response :success
    converted = @card.list.cards.find_by!(title: "Book the photographer")
    assert_equal @card.list.active_cards.maximum(:position), converted.position
    assert_not ChecklistItem.exists?(@item.id)
  end

  test "is a 404 on a card you can't see" do
    theirs = checklist_items(:two)
    post convert_card_checklist_checklist_item_path(theirs.checklist.card, theirs.checklist, theirs), as: :turbo_stream

    assert_response :not_found
    assert ChecklistItem.exists?(theirs.id)
  end

  # Every other way of adding a single card tells the board's and list's watchers.
  test "tells people watching the board or the list, not the person converting" do
    old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    watcher = users(:two)
    boards(:one).board_users.create!(user: watcher)
    ListWatcher.create!(list: @card.list, user: watcher)
    BoardWatcher.create!(board: boards(:one), user: users(:one))

    assert_difference -> { Notification.where(action: "cards_created").count }, 1 do
      post convert_card_checklist_checklist_item_path(@card, @checklist, @item), as: :turbo_stream
    end
    notification = Notification.where(action: "cards_created").last
    assert_equal watcher, notification.recipient
    assert_equal "Book the photographer", notification.notifiable.title
  ensure
    ActiveJob::Base.queue_adapter = old_adapter
  end
end
