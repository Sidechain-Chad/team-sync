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

  # Card members get notifications too, so a removed member who was on a
  # card kept receiving them. Like Trello, leaving a board takes you off its
  # cards (archived ones and those on archived lists included).
  test "removing a member takes them off the board's cards, and only this board's" do
    archived_card = @list.cards.create!(title: "Archived card", archived_at: Time.current)
    other_card = @other_board.lists.first.cards.create!(title: "Elsewhere")
    [@card, archived_card, other_card].each { |c| c.members << @member }

    @membership.destroy

    assert_not_includes @card.reload.members, @member
    assert_not_includes archived_card.reload.members, @member
    assert_includes other_card.reload.members, @member
  end
  # Their card notifications stayed in the bell too, naming cards (and
  # quoting comments) on a board they can no longer open, and each led to a
  # 404. Removal clears the ones about this board's cards and comments,
  # archived ones included, and leaves other boards' alone.
  test "removing a member clears their notifications about this board's cards" do
    actor = users(:one)
    archived_card = @archived_list.cards.create!(title: "On an archived list")
    comment = @card.comments.create!(user: actor, content: "Hi")
    other_card = @other_board.lists.first.cards.create!(title: "Elsewhere")
    gone = [
      Notification.create!(recipient: @member, actor: actor, notifiable: @card, action: "added_to_card"),
      Notification.create!(recipient: @member, actor: actor, notifiable: archived_card, action: "moved"),
      Notification.create!(recipient: @member, actor: actor, notifiable: comment, action: "comment")
    ]
    kept = Notification.create!(recipient: @member, actor: actor, notifiable: other_card, action: "added_to_card")
    someone_elses = Notification.create!(recipient: users(:two), actor: actor, notifiable: @card, action: "added_to_card")

    @membership.destroy

    assert_equal [kept, someone_elses].sort_by(&:id),
                 Notification.where(id: gone.map(&:id) + [kept.id, someone_elses.id]).order(:id).to_a
  end

  # A stray membership row for the board's owner (the owner once added their
  # own email) can be removed or "left", but the owner keeps the board, so
  # nothing of theirs on it may go.
  test "removing the owner's own membership row keeps their cards and watches" do
    owner = @board.user
    stray = @board.board_users.find_or_create_by!(user: owner) # the fixtures already have one
    @card.members << owner
    CardWatcher.create!(card: @card, user: owner)
    BoardWatcher.create!(board: @board, user: owner)

    stray.destroy

    assert_includes @card.reload.members, owner
    assert CardWatcher.exists?(card: @card, user: owner)
    assert BoardWatcher.exists?(board: @board, user: owner)
  end

  # A starred board stayed under Starred boards after leaving it: a tile that
  # 404s, with a star that can't be taken off.
  test "removing a member drops their star on that board, and only that one" do
    BoardFavorite.create!(board: @board, user: @member)
    kept = BoardFavorite.create!(board: @other_board, user: @member)

    @membership.destroy

    assert_equal [kept], BoardFavorite.where(user: @member).to_a
  end

  test "removing the owner's own membership row keeps their star" do
    owner = @board.user
    BoardFavorite.create!(board: @board, user: owner)
    @board.board_users.find_or_create_by!(user: owner).destroy

    assert BoardFavorite.exists?(board: @board, user: owner)
  end
end
