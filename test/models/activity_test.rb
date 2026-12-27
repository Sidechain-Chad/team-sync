require "test_helper"

class ActivityTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @board = boards(:one)
  end

  test "a board event needs no card" do
    activity = Activity.new(user: @user, board: @board, action: "created_board")

    assert activity.valid?, activity.errors.full_messages.to_sentence
  end

  test "every activity belongs to a card or a board" do
    activity = Activity.new(user: @user, action: "created_board")

    assert_not activity.valid?
    assert_includes activity.errors[:base], "Activity needs a card or a board"
  end

  # Trello's wording, read from trello.com board activity 2026-12-23.
  test "board events read as Trello words them" do
    {
      ["created_board", nil] => "created this board",
      ["renamed_board", "My Trello board"] => "renamed this board (from My Trello board)",
      ["changed_board_description", nil] => "changed description of this board",
      ["added_list", "Review"] => "added Review to this board",
      ["archived_list", "Info"] => "archived list Info",
      ["added_member", "Sam Friend"] => "added Sam Friend to this board",
      ["invited_member", nil] => "invited an unconfirmed member to this board",
      ["joined_board", nil] => "joined this board"
    }.each do |(action, description), message|
      assert_equal message, Activity.new(action: action, description: description).message
    end
  end
end
