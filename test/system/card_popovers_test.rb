require "application_system_test_case"

# The card modal and its popovers, held to Trello (measured on trello.com,
# 2026-12-18):
#
#   * the card sits near the top of the window (Trello: 48px) and is only as
#     tall as its content, up to the window height — not a fixed 90vh box
#     centred on the screen;
#   * every popover opens right under the button that opened it, floats above
#     the card (never clipped by the card's scrolling column), stays on screen,
#     and has Trello's header: a centred title and a close ×;
#   * Labels and Members open with a search field focused.
class CardPopoversTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Short card")
    @label = labels(:one)

    sign_in_as users(:one)
    visit board_path(@board)
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end

  test "the card sits near the top and is only as tall as its content" do
    top, height, width, viewport = page.evaluate_script(<<~JS)
      (() => { const r = document.querySelector('[data-modal-target="dialog"]').getBoundingClientRect();
               return [Math.round(r.top), Math.round(r.height), Math.round(r.width), window.innerHeight] })()
    JS

    assert_in_delta 48, top, 4
    assert_operator height, :<, viewport * 0.9 - 10, "a short card should not fill a fixed 90vh box"
    assert_operator width, :<=, 1080
  end

  test "the due date popover opens under its button, on screen, with a title and a close button" do
    trigger = find("button[aria-label='Set due date']")
    trigger.click
    menu = trigger.ancestor("[data-controller~='dropdown']").find("[data-dropdown-target='menu']")

    t, m, vh, vw = page.evaluate_script(<<~JS, trigger, menu)
      (() => { const t = arguments[0].getBoundingClientRect(), m = arguments[1].getBoundingClientRect();
               return [[t.left, t.bottom], [m.left, m.top, m.right, m.bottom], innerHeight, innerWidth] })()
    JS
    assert_operator m[1], :>=, [t[1], vh - (m[3] - m[1]) - 8].min - 1, "popover should start under its button (or shift up only to stay on screen)"
    assert_operator m[3], :<=, vh
    assert_operator m[2], :<=, vw
    assert_in_delta t[0], m[0], 60, "popover should line up with its button"

    within(menu) do
      assert_selector "h3", text: "Dates"
      find("button[aria-label='Close popover']").click
    end
    assert_not menu.visible?
  end

  test "Labels opens with its search focused, and typing filters the labels" do
    @board.labels.create!(color: "blue", name: "Design")
    visit card_path(@card)

    find("button[aria-label='Add labels']").click
    search = find("input[placeholder='Search labels…']")
    assert_equal search, page.active_element

    search.send_keys "desi"
    assert_selector "[id^='label_row_']", text: "Design"
    assert_no_selector "#label_row_#{@label.id}"
  end

  test "Members opens with its search focused" do
    find("button[aria-label='Add members']").click
    assert_equal find("input[placeholder='Search members']"), page.active_element
  end
end
