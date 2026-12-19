require "test_helper"

class CardLinksControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @card = cards(:one)
    sign_in @user
    get board_path(boards(:one)) # the session survives only a successful request
  end

  test "attaching a link re-renders the card and logs it" do
    post card_links_url(@card), params: { card_link: { url: "https://example.com/spec", title: "Spec" } }, as: :turbo_stream

    assert_response :success
    assert_match "Spec", response.body
    assert_equal "Spec", @card.links.last.title
    assert_equal "added_attachment", @card.activities.order(:id).last.action
  end

  test "a bad link shows an error and attaches nothing" do
    assert_no_difference -> { CardLink.count } do
      post card_links_url(@card), params: { card_link: { url: "javascript:alert(1)" } }, as: :turbo_stream
    end
    assert_match(/Url/i, response.body)
  end

  test "removing a link" do
    link = @card.links.create!(url: "https://example.com", user: @user)
    delete card_link_url(@card, link), as: :turbo_stream
    assert_not CardLink.exists?(link.id)
  end

  test "links on a card you can't see are a 404" do
    other = cards(:two)
    link = other.links.create!(url: "https://example.com", user: users(:two))

    post card_links_url(other), params: { card_link: { url: "https://example.com" } }, as: :turbo_stream
    assert_response :not_found

    delete card_link_url(other, link), as: :turbo_stream
    assert_response :not_found
    assert CardLink.exists?(link.id)
  end

  test "a link id from another card is a 404" do
    other_card = @card.list.cards.create!(title: "Other")
    link = other_card.links.create!(url: "https://example.com", user: @user)

    delete card_link_url(@card, link), as: :turbo_stream
    assert_response :not_found
  end
end
