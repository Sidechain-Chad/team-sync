require "application_system_test_case"

# Trello's board menu > Settings (read 2026-12-21): "Card covers enabled" and
# "Show complete status on card front".
class BoardSettingsTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card = lists(:one).cards.create!(title: "Covered card", cover_color: "green")
    sign_in_as users(:one)
    visit board_path(@board)
  end

  test "switching card covers off in the menu takes the cover off the tile" do
    assert_selector "#card_#{@card.id} [data-cover-color=green]"

    verified_interaction("open the board menu", effect: -> { has_button?("Settings") }) do
      find("button[aria-label='Board menu']").click
    end
    click_button "Settings"
    uncheck "Card covers enabled"

    assert_no_selector "#card_#{@card.id} [data-cover-color]"
    assert_eventually(message: "never saved") { !@board.reload.card_covers }
  end

  test "About this board: add a description without leaving the menu" do
    verified_interaction("open the board menu", effect: -> { has_button?("About this board") }) do
      find("button[aria-label='Board menu']").click
    end
    click_button "About this board"

    within("turbo-frame#board_about") do
      click_link "Add a description so everyone knows what this board is for and how you work on it."
      fill_in "board[description]", with: "Plans for the spring launch."
      click_button "Save"
      assert_text "Plans for the spring launch."
      assert_link "Edit"
    end
    assert_eventually(message: "never saved") { @board.reload.description == "Plans for the spring launch." }
  end
end
