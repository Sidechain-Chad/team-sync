require "test_helper"

# Trello archives lists rather than deleting them: an archived list leaves
# the board (and every listing), keeps its cards, and can be sent back.
class ListArchiveTest < ActiveSupport::TestCase
  setup do
    @user  = users(:one)
    @board = boards(:one)
    @list  = @board.lists.create!(name: "To archive")
    @card  = @list.cards.create!(title: "Inside it")
  end

  test "archive! takes the list off the board but keeps it and its cards" do
    @list.archive!

    assert_not_includes @board.reload.lists, @list
    assert_includes @board.archived_lists, @list
    assert List.exists?(@list.id)
    assert_equal @list.id, @card.reload.list_id
  end

  test "listings skip archived lists; authorization still finds them" do
    @list.archive!

    assert_not_includes @user.open_lists, @list
    assert_not_includes @user.open_cards, @card
    assert_includes @user.all_lists, @list
  end

  test "unarchive! sends the list back to the end of the board" do
    @list.archive!
    @list.unarchive!

    assert_equal @list, @board.reload.lists.last
  end

  test "deleting the board deletes its archived lists too" do
    @list.archive!
    @board.destroy

    assert_not List.exists?(@list.id)
  end
end
