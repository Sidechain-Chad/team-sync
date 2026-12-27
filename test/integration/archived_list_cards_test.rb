require "test_helper"

# A card on an archived list isn't on the board, whatever its own state. As
# in Trello, which offers no "Send to board" for one, it can't be restored by
# itself: it would leave the archive and show up nowhere.
class ArchivedListCardsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @board = boards(:one)
    @list = @board.lists.create!(name: "Shelved")
    @card = @list.cards.create!(title: "Archived first")
    @card.archive!
    @list.archive!
    sign_in users(:one)
    get board_path(@board)
  end

  teardown { ActiveJob::Base.queue_adapter = @old_adapter }

  test "restoring from the panel is refused, saying to send the list back first" do
    patch unarchive_card_url(@card, from_archive: true)

    assert @card.reload.archived?
    assert_redirected_to archive_board_url(@board)
    assert_match "Shelved", flash[:alert]
  end

  test "restoring from the open card is refused in place" do
    patch unarchive_card_url(@card, from_modal: true), as: :turbo_stream

    assert_response :success
    assert @card.reload.archived?
    assert_match "Send the list", response.body
  end

  test "the panel offers no Restore for it, and does for a card on a live list" do
    live = lists(:one).cards.create!(title: "Live list card")
    live.archive!

    get archive_board_url(@board), headers: { "Turbo-Frame" => "board_panel" }
    assert_select "form[action^='#{unarchive_card_path(live)}']", 1
    assert_select "form[action^='#{unarchive_card_path(@card)}']", 0

    get archive_board_url(@board)
    assert_select "form[action^='#{unarchive_card_path(live)}']", 1
    assert_select "form[action^='#{unarchive_card_path(@card)}']", 0
  end

  test "once the list is back, the card restores" do
    @list.unarchive!
    patch unarchive_card_url(@card, from_archive: true)
    assert_not @card.reload.archived?
  end

  test "Convert to card is refused on an archived list" do
    item = @card.checklists.create!(title: "Steps").checklist_items.create!(content: "Book it")

    assert_no_difference "Card.count" do
      post convert_card_checklist_checklist_item_url(@card, item.checklist, item), as: :turbo_stream
    end
    assert_response :success
    assert ChecklistItem.exists?(item.id)
    assert_match "archived", response.body
  end
end
