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

  # Review finding: when one name starts another's ("Al" / "Al Smith"),
  # "@Al Smith" also matched "@Al" (it is followed by a space), so both were
  # added and notified, and stripping "@Al" first left "Smith" in the title.
  # The longest name wins, and each match is consumed before the next.
  test "the longest member name wins when one name starts another" do
    @user.update!(name: "Al Smith")
    al = User.create!(email: "al@example.com", password: "password", name: "Al")
    @board.board_users.create!(user: al)

    post list_cards_url(@list), params: { card: { title: "Call @Al Smith" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "Call", card.title
    assert_equal [@user], card.members.to_a
  end

  test "both names still match when both are typed" do
    @user.update!(name: "Al Smith")
    al = User.create!(email: "al2@example.com", password: "password", name: "Al")
    @board.board_users.create!(user: al)

    post list_cards_url(@list), params: { card: { title: "Ping @Al and @Al Smith" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "Ping and", card.title
    assert_equal [al, @user].sort_by(&:id), card.members.sort_by(&:id)
  end

  test "the longest label name wins too" do
    qa = @board.labels.create!(color: "red", name: "QA")
    blocked = @board.labels.create!(color: "orange", name: "QA Blocked")

    post list_cards_url(@list), params: { card: { title: "Checkout #QA Blocked" } }, as: :turbo_stream

    card = @list.cards.order(:id).last
    assert_equal "Checkout", card.title
    assert_equal [blocked], card.labels.to_a
    assert_not_includes card.labels, qa
  end
end
