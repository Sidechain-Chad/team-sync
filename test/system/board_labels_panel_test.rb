require "application_system_test_case"

# Trello's board menu > Labels (read 2026-12-21): the board's labels, managed
# without opening a card.
class BoardLabelsPanelTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @label = @board.labels.create!(color: "sky", name: "Panel label")
    sign_in_as users(:one)
    visit board_path(@board)
  end

  def open_labels_panel
    verified_interaction("open the board menu", effect: -> { has_button?("Labels") }) do
      find("button[aria-label='Board menu']").click
    end
    click_button "Labels"
    assert_selector "turbo-frame#board_labels", text: "Create a new label"
  end

  test "rename a label with Save, then Delete it, without leaving the panel" do
    open_labels_panel
    find("a[aria-label='Edit label Panel label']").click

    within("turbo-frame#board_labels") do
      fill_in "label[name]", with: "Renamed in panel"
      click_button "Save"
      assert_text "Create a new label"
      assert_selector "li", text: "Renamed in panel"
    end
    assert_eventually(message: "never renamed") { @label.reload.name == "Renamed in panel" }

    find("a[aria-label='Edit label Renamed in panel']").click
    within("turbo-frame#board_labels") do
      accept_confirm { click_button "Delete" }
      assert_text "Create a new label"
    end
    assert_eventually(message: "never deleted") { !Label.exists?(@label.id) }
  end

  test "Enable colorblind friendly mode applies at once and is saved" do
    open_labels_panel
    click_button "Enable colorblind friendly mode"

    assert_selector "html[data-colorblind]"
    assert_button "Disable colorblind friendly mode"
    assert_eventually(message: "never saved") { users(:one).reload.colorblind }
  end
end
