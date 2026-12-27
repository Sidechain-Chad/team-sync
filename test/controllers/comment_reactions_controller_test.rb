require "test_helper"

# Trello's comment reactions: an emoji chip under a comment, with a count;
# clicking it adds or takes back your own.
class CommentReactionsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  setup do
    @user = users(:one)
    @comment = comments(:one)
    sign_in @user
    get board_path(boards(:one)) # the session survives only a successful request
  end

  test "toggling a reaction adds it, and toggling again takes it back" do
    post comment_reactions_url(@comment, emoji: "👍"), as: :turbo_stream
    assert_response :success
    assert_equal ["👍"], @comment.reactions.where(user: @user).pluck(:emoji)
    assert_match "👍", response.body

    post comment_reactions_url(@comment, emoji: "👍"), as: :turbo_stream
    assert_empty @comment.reactions.reload
  end

  # A double-click sends two toggles at once: both look for the reaction,
  # find none, and both add it. The second used to fail on the uniqueness
  # rule (a 500). Here the other click's insert lands right after this
  # request's lookup, which is exactly that race.
  test "a double-click that adds the same reaction twice keeps one and answers normally" do
    react_during_race(after_lookup: 1) { assert_reacted_once } # caught by the uniqueness validation
  end

  # Truly simultaneous, both requests also pass the validation's own lookup,
  # and the database's unique index stops the second insert.
  test "a double-click caught by the unique index answers normally too" do
    react_during_race(after_lookup: 2) { assert_reacted_once }
  end

  test "an emoji outside the set is refused" do
    assert_no_difference -> { CommentReaction.count } do
      post comment_reactions_url(@comment, emoji: "<script>"), as: :turbo_stream
    end
    assert_response :unprocessable_entity
  end

  test "reacting to a comment you can't see is a 404" do
    assert_no_difference -> { CommentReaction.count } do
      post comment_reactions_url(comments(:two), emoji: "👍"), as: :turbo_stream
    end
    assert_response :not_found
  end

  test "a reaction is broadcast to everyone viewing the card" do
    stream_name = Turbo::StreamsChannel.send(:stream_name_from, @comment.card)
    broadcasts = capture_broadcasts(stream_name) do
      post comment_reactions_url(@comment, emoji: "🎉"), as: :turbo_stream
    end
    assert_match(/action="replace" target="#{ActionView::RecordIdentifier.dom_id(@comment, :reactions)}"/, broadcasts.join)
    assert_match "🎉", broadcasts.join
  end

  test "the card modal's query count stays flat as reacted comments grow" do
    card = @comment.card
    small = modal_queries(card, 2)
    large = modal_queries(card, 6)
    assert_equal small, large, "reactions added a query per comment"
  end

  private

  # POSTs a 👍 toggle while the other click's 👍 lands right after this
  # request's nth lookup of comment_reactions (race_insert, test_helper).
  def react_during_race(after_lookup:)
    race_insert("comment_reactions", { comment_id: @comment.id, user_id: @user.id, emoji: "👍" }, after_lookup: after_lookup) do
      post comment_reactions_url(@comment, emoji: "👍"), as: :turbo_stream
    end
    yield
  end

  def assert_reacted_once
    assert_response :success
    assert_equal ["👍"], @comment.reactions.where(user: @user).pluck(:emoji)
    assert_match "👍", response.body
  end

  def modal_queries(card, comment_count)
    card.comments.where.not(id: @comment.id).destroy_all
    comment_count.times do |i|
      c = card.comments.create!(content: "c#{i}", user: @user)
      c.reactions.create!(user: @user, emoji: "👍")
      c.reactions.create!(user: users(:two), emoji: "❤️")
    end
    sign_in @user
    count_queries { get card_url(card), headers: { "Turbo-Frame" => "modal" } }
  end

  # The broadcast used to replace the whole comment, wiping out the text its
  # author was typing into the open edit form.
  test "a reaction re-renders only the reactions, never the comment's body" do
    broadcasts = capture_broadcasts(@comment.card.to_gid_param) do
      post comment_reactions_url(@comment, emoji: "👍"), as: :turbo_stream
    end

    expected = [["replace", "reactions_comment_#{@comment.id}"]]
    assert_equal expected, broadcast_targets(broadcasts)
    assert_equal expected, broadcast_targets([response.body])
    assert_match "👍", broadcasts.sole
  end

  test "the reactions sit outside the frame the comment is edited in" do
    get card_url(@comment.card), headers: MODAL_FRAME
    assert_select "#reactions_comment_#{@comment.id}", 1
    assert_select "#body_comment_#{@comment.id} #reactions_comment_#{@comment.id}", 0
  end
end
