require "test_helper"

# Card covers, held to Trello: the first image is the cover; a later image
# doesn't replace it; Make cover picks another; Remove cover leaves the card
# coverless even though it still has images, until the next image upload;
# a non-image never becomes the cover.
class CardCoverTest < ActiveSupport::TestCase
  setup do
    ActiveJob::Base.queue_adapter = :test
    @card = lists(:one).cards.create!(title: "Has pictures")
    @user = users(:one)
  end

  test "the first uploaded image becomes the cover" do
    attach("test.png")

    assert_equal @card.attachments.first, @card.reload.cover_image
  end

  test "a later image does not replace the cover" do
    attach("test.png")
    first = @card.reload.cover_image
    attach("test.png")

    assert_equal first, @card.reload.cover_image
  end

  test "a non-image is never the cover" do
    attach("test.txt")
    assert_nil @card.reload.cover_image
  end

  test "Remove cover leaves no cover; the next image uploaded becomes it" do
    attach("test.png")
    @card.reload.update!(cover_attachment_id: nil, cover_removed: true)
    assert_nil @card.reload.cover_image

    attach("test.png")
    assert_equal @card.attachments.order(:created_at).last, @card.reload.cover_image
  end

  test "Make cover picks a specific image" do
    attach("test.png")
    attach("test.png")
    second = @card.reload.attachments.order(:created_at).last
    @card.update!(cover_attachment_id: second.id)

    assert_equal second, @card.reload.cover_image
  end

  test "a copied card keeps its cover" do
    attach("test.png")
    copy = @card.reload.copy_to(list: lists(:one), title: "Copy", user: @user)

    assert copy.cover_image, "the copy should have a cover"
    assert_equal @card.cover_image.blob_id, copy.cover_image.blob_id
  end

  private

  def attach(name)
    file = Rack::Test::UploadedFile.new(file_fixture(name), name.end_with?(".png") ? "image/png" : "text/plain")
    result = CardAttachmentService.new(card: @card, user: @user, files: [file]).call
    assert result.success?, result.error
  end
end
