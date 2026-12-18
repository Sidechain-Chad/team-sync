require "test_helper"

# Make cover / Remove cover (Trello). Scoped like every other card write:
# a card on a board you can't see is a 404.
class CardCoverRequestsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    ActiveJob::Base.queue_adapter = :test
    @user = users(:one)
    @card = lists(:one).cards.create!(title: "Pictures")
    2.times do
      @card.attachments.attach(io: file_fixture("test.png").open, filename: "test.png", content_type: "image/png")
    end
    @first, @second = @card.attachments.order(:id).to_a
    @card.update!(cover_attachment_id: @first.id)
    sign_in @user
    get board_path(boards(:one)) # establish the session before any 404
  end

  test "Make cover switches the cover and re-renders the card" do
    patch make_cover_card_attachment_path(@card, @second), as: :turbo_stream

    assert_response :success
    assert_match(/target="modal"/, response.body)
    assert_equal @second.id, @card.reload.cover_attachment_id
  end

  test "Remove cover leaves the card without one" do
    patch remove_cover_card_attachment_path(@card, @first), as: :turbo_stream

    assert_response :success
    assert_nil @card.reload.cover_image
    assert @card.cover_removed?
  end

  test "a non-image can't be made the cover" do
    @card.attachments.attach(io: file_fixture("test.txt").open, filename: "test.txt", content_type: "text/plain")
    text = @card.attachments.order(:id).last
    patch make_cover_card_attachment_path(@card, text), as: :turbo_stream

    assert_equal @first.id, @card.reload.cover_attachment_id
  end

  test "covers on a card you can't see are a 404" do
    theirs = cards(:two)
    theirs.attachments.attach(io: file_fixture("test.png").open, filename: "test.png", content_type: "image/png")
    patch make_cover_card_attachment_path(theirs, theirs.attachments.first), as: :turbo_stream

    assert_response :not_found
  end

  test "a colour cover replaces the image cover, and an unknown colour is ignored" do
    patch cover_card_path(@card, color: "purple"), as: :turbo_stream
    assert_equal "purple", @card.reload.cover_color
    assert_nil @card.cover_image

    patch cover_card_path(@card, color: "chartreuse"), as: :turbo_stream
    assert_equal "purple", @card.reload.cover_color

    patch make_cover_card_attachment_path(@card, @second), as: :turbo_stream
    assert_nil @card.reload.cover_color
    assert_equal @second, @card.cover_image
  end

  test "the cover action is a 404 on a card you can't see" do
    patch cover_card_path(cards(:two), color: "red"), as: :turbo_stream
    assert_response :not_found
  end
end
