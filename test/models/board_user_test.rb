require "test_helper"

# Review finding: someone removed from a board kept their board, list and
# card watches on it, so notifications (card titles included) kept reaching
# a person who no longer has access. Removal now drops every watch they had
# on that board, and only that board.
class BoardUserTest < ActiveSupport::TestCase
  setup do
    @board = boards(:one)
    @member = User.create!(email: "leaving@example.com", password: "password", name: "Leaving")
    @membership = @board.board_users.create!(user: @member)

    @list = @board.lists.create!(name: "Watched list")
    @archived_list = @board.lists.create!(name: "Shelved")
    @card = @list.cards.create!(title: "Watched card")

    BoardWatcher.create!(board: @board, user: @member)
    ListWatcher.create!(list: @list, user: @member)
    ListWatcher.create!(list: @archived_list, user: @member)
    @archived_list.archive!
    CardWatcher.create!(card: @card, user: @member)

    # A watch on another board they stay on.
    @other_board = Board.create!(name: "Still a member", user: users(:one))
    @other_board.board_users.create!(user: @member)
    @kept = ListWatcher.create!(list: @other_board.lists.create!(name: "Kept"), user: @member)
  end

  test "removing a member drops all their watches on that board" do
    @membership.destroy

    assert_not BoardWatcher.exists?(board: @board, user: @member)
    assert_empty ListWatcher.where(user: @member, list_id: @board.every_list.select(:id))
    assert_not CardWatcher.exists?(card: @card, user: @member)
  end

  test "watches on their other boards stay" do
    @membership.destroy
    assert ListWatcher.exists?(@kept.id)
  end

  test "a removed member is no longer a subscriber of the board's cards" do
    @membership.destroy
    assert_not_includes @card.reload.subscribers, @member
  end
end
