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
    assert_match(/action="replace" target="#{ActionView::RecordIdentifier.dom_id(@comment)}"/, broadcasts.join)
    assert_match "🎉", broadcasts.join
  end

  test "the card modal's query count stays flat as reacted comments grow" do
    card = @comment.card
    small = modal_queries(card, 2)
    large = modal_queries(card, 6)
    assert_equal small, large, "reactions added a query per comment"
  end

  private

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
end
