require "test_helper"

# Trello's list menu "Watch": watching a list subscribes you to every card on
# it (Card#subscribers), like watching the board or the card.
class ListWatchTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @list = lists(:one)
    @card = @list.cards.create!(title: "Followed through the list")
    sign_in @user
    get board_path(boards(:one)) # establish the session before any 404
  end

  test "toggle_watch starts and stops watching a list" do
    patch toggle_watch_list_path(@list), as: :turbo_stream
    assert @list.reload.watched_by?(@user)
    assert_includes @card.reload.subscribers, @user

    patch toggle_watch_list_path(@list), as: :turbo_stream
    assert_not @list.reload.watched_by?(@user)
  end

  test "the watch status frame shows the current state" do
    get watch_status_list_path(@list)
    assert_select "button", text: /Watch/

    @list.list_watchers.create!(user: @user)
    get watch_status_list_path(@list)
    assert_select "button", text: /Watching/
  end

  test "watching a list you can't see is a 404" do
    patch toggle_watch_list_path(lists(:two)), as: :turbo_stream
    assert_response :not_found
  end

  test "deactivating an account stops its list watching" do
    @list.list_watchers.create!(user: @user)
    @user.deactivate!
    assert_not @list.reload.watched_by?(@user)
  end
end
