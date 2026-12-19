require "application_system_test_case"

# Trello: drop files onto an open card to attach them.
class AttachmentDropTest < ApplicationSystemTestCase
  setup do
    @card = lists(:one).cards.create!(title: "Drop zone")
    sign_in_as users(:one)
    visit card_path(@card)
    assert_selector "[data-modal-target='dialog']"
  end

  test "dropping a file on the card attaches it" do
    # Selenium can't drag a file in from the OS, so build one in the page and
    # dispatch the same drag events a real drop produces.
    page.execute_script(<<~JS)
      const dialog = document.querySelector('[data-modal-target="dialog"]')
      const data = new DataTransfer()
      data.items.add(new File(["hello"], "notes.txt", { type: "text/plain" }))
      for (const type of ["dragenter", "dragover", "drop"]) {
        dialog.dispatchEvent(new DragEvent(type, { bubbles: true, cancelable: true, dataTransfer: data }))
      }
    JS

    assert_eventually(message: "file never attached") { @card.reload.attachments.attached? }
    assert_equal "notes.txt", @card.attachments.first.filename.to_s
  end
end
