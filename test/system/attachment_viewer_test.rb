require "application_system_test_case"

# Trello's attachment viewer and attachment Edit (rename), on the card back.
class AttachmentViewerTest < ApplicationSystemTestCase
  # Capybara here doesn't match aria-label, so icon buttons are found by it.
  setup do
    @card = lists(:one).cards.create!(title: "Files")
    @card.attachments.attach(io: file_fixture("test.png").open, filename: "plan.png", content_type: "image/png")
    @card.attachments.attach(io: file_fixture("test.txt").open, filename: "notes.txt", content_type: "text/plain")
    @image, @text = @card.attachments_attachments.order(:id).to_a

    sign_in_as users(:one)
    visit card_path(@card)
  end

  test "a thumbnail opens the viewer; arrows step through; Escape closes the viewer, not the card" do
    find("button[aria-label='Preview plan.png']").click

    within("dialog[open]") do
      assert_selector "h2", text: "plan.png"
      assert_selector "img[alt='plan.png']"
      assert_link "Download"

      find("button[aria-label='Next attachment']").click
      assert_selector "h2", text: "notes.txt"
      assert_text "There is no preview available for this attachment."
    end

    find("dialog[open]").send_keys(:arrow_left)
    within("dialog[open]") { assert_selector "h2", text: "plan.png" }

    # The board shortcut `c` archives the hovered/open card: it must not fire
    # behind the viewer.
    find("dialog[open]").send_keys("c")
    find("dialog[open]").send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_selector "#attachment_#{@image.id}", text: "plan.png"
    refute @card.reload.archived?
  end

  test "Edit renames the file in place" do
    within("#attachment_#{@image.id}") { click_button "Edit" }
    fill_in "File name", with: "floor plan.png"
    click_button "Update"

    within("#attachment_#{@image.id}") { assert_text "floor plan.png" }
    assert_eventually(message: "file was never renamed") { @image.reload.filename.to_s == "floor plan.png" }

    # The viewer reads the replaced row, not a stale copy.
    find("button[aria-label='Preview floor plan.png']").click
    within("dialog[open]") { assert_selector "h2", text: "floor plan.png" }
  end
end
