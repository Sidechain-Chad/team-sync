require "test_helper"

# Trello: typing "@Member" or "#Label" in the add-card composer assigns that
# member / label to the new card, and the tokens drop out of its title.
class ComposerTokensTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user  = users(:one)
    @user.update!(name: "Ada Lovelace")
    @board = boards(:one)
    @list  = lists(:one)
    @label = @board.labels.create!(color: "green", name: "Needs QA")
    sign_in @user
  end

  test "@member and #label tokens are applied and removed from the title" do
    post list_cards_url(@list), params: { card: { title: "Fix login @Ada Lovelace #Needs QA" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "Fix login", card.title
    assert_includes card.members, @user
    assert_includes card.labels, @label
  end

  test "an unnamed label matches its colour, case-insensitively" do
    blue = @board.labels.find_by!(color: "blue", name: [nil, ""])
    post list_cards_url(@list), params: { card: { title: "Paint it #BLUE" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "Paint it", card.title
    assert_includes card.labels, blue
  end

  test "text that matches nobody stays in the title" do
    post list_cards_url(@list), params: { card: { title: "Email bob@example.com about #nothing" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "Email bob@example.com about #nothing", card.title
    assert_empty card.members
  end

  test "a title that is only tokens keeps its text rather than going blank" do
    post list_cards_url(@list), params: { card: { title: "@Ada Lovelace" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "@Ada Lovelace", card.title
  end
end
