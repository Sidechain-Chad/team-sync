require "application_system_test_case"

# Trello's label editor shows a live preview: it follows the title and colour
# as you change them.
class LabelPreviewTest < ApplicationSystemTestCase
  setup do
    @card = lists(:one).cards.create!(title: "Gets a label")
    sign_in_as users(:one)
    visit card_path(@card)
    find("button[aria-label='Add labels']").click
    click_link "Create a new label"
  end

  test "the preview follows the title and the chosen colour" do
    preview = find("#label_form_preview_new")

    find("#new_label_row input[name='label[name]']").send_keys "Urgent"
    assert_equal "Urgent", preview.text

    find("#new_label_row input[aria-label='Red']", visible: :all).ancestor("label").click
    assert_includes preview[:class], helper_red_class
  end

  private

  def helper_red_class
    ApplicationController.helpers.label_solid_class("red").split.first
  end
end
