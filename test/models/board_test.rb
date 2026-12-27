require "test_helper"

class BoardTest < ActiveSupport::TestCase
  # Trello: a new board starts with no lists (and the "Add a list" composer
  # open). It used to be seeded with To Do / Doing / Done.
  test "a new board starts with no lists" do
    user = User.create!(email: "test@example.com", password: "password")
    board = Board.create!(name: "New Board", user: user)

    assert_equal 0, board.lists.count
  end

  test "background_preset is optional and must index the palette" do
    user = User.create!(email: "preset@example.com", password: "password")
    assert Board.new(name: "B", user: user).valid?
    assert Board.new(name: "B", user: user, background_preset: 0).valid?
    assert_not Board.new(name: "B", user: user, background_preset: 99).valid?
  end

  test "should seed default labels after creation" do
    user = User.create!(email: "test2@example.com", password: "password")
    board = Board.create!(name: "Another Board", user: user)

    assert_not_empty board.labels
    assert_equal Label::COLORS.count, board.labels.count
  end

  test "favorited_by? returns true if favorite exists" do
    user = User.create!(email: "fav@example.com", password: "password")
    board = Board.create!(name: "Fav Board", user: user)
    BoardFavorite.create!(board: board, user: user)
    assert board.favorited_by?(user)
  end

  test "favorited_by? returns false if favorite does not exist" do
    user = User.create!(email: "nofav@example.com", password: "password")
    board = Board.create!(name: "No Fav Board", user: user)
    assert_not board.favorited_by?(user)
  end

  test "invite_users adds accounts and invites new addresses, one result each" do
    owner = User.create!(email: "owner@example.com", password: "password")
    board = Board.create!(name: "Invite Board", user: owner)
    real = User.create!(email: "real@example.com", password: "password")

    results = board.invite_users("#{real.email}, ghost@example.com", owner)

    assert_equal %i[added invited], results.map(&:status)
    assert_includes board.board_users.map(&:user), real
    assert_equal ["ghost@example.com"], board.invitations.pluck(:email)
  end

  test "invite_users skips the inviter's own address, as Share skips the owner" do
    owner = User.create!(email: "owner3@example.com", password: "password")
    board = Board.create!(name: "Invite Board 3", user: owner)

    assert_equal [:owner], board.invite_users(owner.email, owner).map(&:status)
    assert_empty board.board_users.where(user: owner)
    assert_empty board.invitations
  end

  test "join adds a member once and logs it once; the owner never gets a row" do
    owner = User.create!(email: "owner4@example.com", password: "password")
    board = Board.create!(name: "Join Board", user: owner)
    joiner = User.create!(email: "joiner4@example.com", password: "password")

    assert board.join(joiner)
    assert_not board.join(joiner)
    assert_not board.join(owner)

    assert_equal [joiner], board.members.to_a
    assert_equal ["joined_board"], board.board_activities.pluck(:action)
  end

  # Trello: a copied board looks and behaves like the original.
  test "a copy keeps the background colour, description, tile settings and template cards" do
    user = User.create!(email: "copier@example.com", password: "password")
    board = user.boards.create!(name: "Source", background_preset: 3, description: "What this is for",
                                show_complete_status: false, card_covers: false)
    list = board.lists.create!(name: "To do")
    list.cards.create!(title: "Bug report", template: true)
    list.cards.create!(title: "Ordinary")

    copy = board.copy_to(user: user).reload

    assert_equal 3, copy.background_preset
    assert_equal "What this is for", copy.description
    assert_not copy.show_complete_status
    assert_not copy.card_covers
    assert_equal({ "Bug report" => true, "Ordinary" => false },
                 copy.lists.sole.cards.to_h { |card| [card.title, card.template?] })
  end

  test "a copied list keeps its template cards" do
    list = boards(:one).lists.create!(name: "Templates")
    list.cards.create!(title: "Bug report", template: true)

    copy = list.copy_to(board: list.board, name: "Copy", user: users(:one))
    assert copy.cards.sole.template?
  end
end
