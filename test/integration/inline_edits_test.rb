require "test_helper"

# Authorization for the Trello-style inline edits (checklist title, checklist
# item text, own comment). Every id resolves through the user's scopes, so a
# board you can't see is a 404; a comment is editable by its author only, so
# another member's comment on a shared board is a 404 too.
class InlineEditsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @card = cards(:one)
    @checklist = checklists(:one)
    @item = checklist_items(:one)

    @their_card = cards(:two) # boards(:two): user one has no access
    @their_checklist = checklists(:two)
    @their_item = checklist_items(:two)

    sign_in @user
    # sign_in applies to the NEXT request only, and a request that ends in a
    # 404 never writes the session cookie, so a second request after one
    # would be signed out. One ordinary request first establishes the session.
    get board_path(boards(:one))
  end

  # --- checklist title ---

  test "renames a checklist on your own board" do
    patch card_checklist_path(@card, @checklist), params: { checklist: { title: "Launch steps" } }, as: :turbo_stream

    assert_response :success
    assert_equal "Launch steps", @checklist.reload.title
  end

  test "a blank checklist title is rejected and the old title kept" do
    patch card_checklist_path(@card, @checklist), params: { checklist: { title: " " } }, as: :turbo_stream

    assert_response :success
    assert_equal "MyString", @checklist.reload.title
  end

  test "checklist edit and update are 404 on someone else's board" do
    get edit_card_checklist_path(@their_card, @their_checklist)
    assert_response :not_found

    patch card_checklist_path(@their_card, @their_checklist), params: { checklist: { title: "Nope" } }, as: :turbo_stream
    assert_response :not_found
    assert_equal "MyString", @their_checklist.reload.title
  end

  test "a checklist id from another card is a 404 even through your own card" do
    patch card_checklist_path(@card, @their_checklist), params: { checklist: { title: "Nope" } }, as: :turbo_stream
    assert_response :not_found
  end

  # --- checklist item text ---

  test "edits a checklist item's text" do
    patch card_checklist_checklist_item_path(@card, @checklist, @item),
          params: { checklist_item: { content: "Write the post" } }, as: :turbo_stream

    assert_response :success
    assert_equal "Write the post", @item.reload.content
  end

  test "checklist item edit is 404 on someone else's board" do
    get edit_card_checklist_checklist_item_path(@their_card, @their_checklist, @their_item)
    assert_response :not_found
  end

  # --- comments ---

  test "edits your own comment" do
    comment = comments(:one)
    patch card_comment_path(@card, comment), params: { comment: { content: "Edited words" } }, as: :turbo_stream

    assert_response :success
    assert_equal "Edited words", comment.reload.content
  end

  test "another member's comment on a shared board can't be edited" do
    BoardUser.create!(board: boards(:one), user: users(:two))
    theirs = @card.comments.create!(content: "Mine, says two", user: users(:two))

    get edit_card_comment_path(@card, theirs)
    assert_response :not_found

    patch card_comment_path(@card, theirs), params: { comment: { content: "Hijacked" } }, as: :turbo_stream
    assert_response :not_found
    assert_equal "Mine, says two", theirs.reload.content
  end

  test "a blank comment edit is rejected and the comment kept" do
    comment = comments(:one)
    patch card_comment_path(@card, comment), params: { comment: { content: "  " } }, as: :turbo_stream

    assert_response :success
    assert_equal "MyText", comment.reload.content
  end
end
