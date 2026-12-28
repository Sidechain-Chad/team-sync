require "application_system_test_case"

# The attachment list's Make cover / Remove cover buttons (Trello).
class CardCoverButtonsTest < ApplicationSystemTestCase
  setup do
    @card = lists(:one).cards.create!(title: "Pictures")
    2.times do
      @card.attachments.attach(io: file_fixture("test.png").open, filename: "test.png", content_type: "image/png")
    end
    @first, @second = @card.attachments_attachments.order(:id).to_a
    @card.update!(cover_attachment_id: @first.id)

    sign_in_as users(:one)
    visit card_path(@card)
  end

  test "Make cover moves the cover; Remove cover takes it away" do
    within("#attachment_#{@first.id}") { assert_selector "[data-cover-badge]" }
    within("#attachment_#{@second.id}") { click_button "Make cover" }

    within("#attachment_#{@second.id}") { assert_selector "[data-cover-badge]" }
    assert_eventually(message: "cover never moved") { @card.reload.cover_attachment_id == @second.id }

    within("#attachment_#{@second.id}") { click_button "Remove cover" }
    within("#attachment_#{@second.id}") { assert_button "Make cover" }
    assert_eventually(message: "cover never removed") { @card.reload.cover_removed? }
  end
end
