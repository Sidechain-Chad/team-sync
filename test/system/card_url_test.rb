require "application_system_test_case"

# Card URLs, held to Trello (checked against trello.com on 2026-12-18):
#
#   * opening a card puts the card's own URL in the address bar, so it can be
#     copied, shared and bookmarked;
#   * that URL opened directly shows the card over its board (it used to show
#     the card over an empty page);
#   * Back closes the card again, and closing puts the board URL back;
#   * Back to a card's URL opens the card again, however it was first opened.
class CardUrlTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Has an address")

    sign_in_as users(:one)
  end

  teardown { go_online }

  test "opening a card shows its URL and closing it restores the board's" do
    visit board_path(@board)
    open_card

    assert_current_path card_path(@card)

    verified_interaction("close via the X", effect: -> { has_no_selector?("[data-modal-target='dialog']") }) do
      find("a[aria-label='Close card']").click
    end
    assert_current_path board_path(@board)
    assert_selector "#board_lists"
  end

  test "a card URL opened directly shows the card over its board" do
    visit card_path(@card)

    assert_selector "[role='dialog'][aria-modal='true']"
    assert_selector "#card_modal_title_#{@card.id}", text: "Has an address"
    assert_selector "#board_lists", visible: :all
    assert_selector "#card_#{@card.id}", visible: :all

    press_escape
    assert_no_selector "[data-modal-target='dialog']"
    assert_current_path board_path(@board)
  end

  test "Back closes an open card" do
    visit board_path(@board)
    open_card
    assert_current_path card_path(@card)

    page.go_back

    assert_current_path board_path(@board)
    assert_no_selector "[data-modal-target='dialog']"
    assert_selector "#board_lists"
  end

  test "Back to a card that was opened by its URL opens it again" do
    visit card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}"

    execute_script("window.stillHere = true")
    leave_for boards_path
    page.go_back

    assert_current_path card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}", text: "Has an address"
    assert_selector "#board_lists", visible: :all
    assert evaluate_script("window.stillHere"), "the browser loaded the page from scratch"
  end

  # Which draws the card again, without the address it was loaded from.
  test "Back to a card that was opened by its URL, and changed, opens it again" do
    visit card_path(@card)
    verified_interaction("mark it complete", effect: -> { has_selector?("[role='dialog'] button[title='Mark incomplete']") }) do
      find("[role='dialog'] button[title='Mark complete']").click
    end

    leave_for boards_path
    page.go_back

    assert_selector "#card_modal_title_#{@card.id}", text: "Has an address"
  end

  # The arrow keys, which change the card and the address but not the page.
  test "Back to a card that was opened by its URL, then left for the next one, opens it again" do
    other = @card.list.cards.create!(title: "The next one")
    visit card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}"
    verified_interaction("go to the next card", effect: -> { has_selector?("#card_modal_title_#{other.id}") }) do
      page.driver.browser.action.send_keys(:arrow_right).perform
    end
    assert_current_path card_path(other)

    leave_for boards_path
    page.go_back
    assert_selector "#card_modal_title_#{other.id}", text: "The next one"
    page.go_back
    assert_current_path card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}", text: "Has an address"
  end

  test "Back to a card that has been deleted since says it isn't there" do
    visit card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}"
    leave_for boards_path
    @card.destroy!

    # The page people get, rather than Rails' own for developers.
    app = Rails.application.env_config
    detailed = app["action_dispatch.show_detailed_exceptions"]
    app["action_dispatch.show_detailed_exceptions"] = false
    page.go_back

    assert_text "The page you were looking for doesn't exist"
    assert_no_text "Content missing"
  ensure
    app["action_dispatch.show_detailed_exceptions"] = detailed if app
  end

  test "Back to a card after being signed out asks you to sign in" do
    visit card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}"
    leave_for boards_path
    page.driver.browser.manage.delete_all_cookies
    page.go_back

    assert_selector "h2", text: "Welcome back"
    assert_no_text "Content missing"
  end

  test "Back to a card's URL while offline still shows its board" do
    visit card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}"
    leave_for boards_path
    go_offline
    page.go_back

    assert_current_path card_path(@card)
    assert_selector "#card_#{@card.id}"
  end

  test "Back after closing a card that was opened by its URL opens it again" do
    visit card_path(@card)
    close_card
    page.go_back

    assert_current_path card_path(@card)
    assert_selector "#card_modal_title_#{@card.id}", text: "Has an address"
  end

  test "Back to the board doesn't open a card that was closed" do
    visit card_path(@card)
    close_card
    leave_for boards_path
    page.go_back

    assert_current_path board_path(@board)
    assert_selector "#board_lists"
    assert_no_selector "[data-modal-target='dialog']"
  end

  private

  def leave_for(path)
    execute_script("window.Turbo.visit(arguments[0])", path)
    assert_current_path path
    assert_no_selector "#board_lists", visible: :all
  end

  def close_card
    assert_selector "#card_modal_title_#{@card.id}"
    press_escape
    assert_no_selector "[data-modal-target='dialog']"
    assert_current_path board_path(@board)
  end

  def open_card
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end
end
