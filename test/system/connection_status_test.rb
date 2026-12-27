require "application_system_test_case"

# The notice shown when the connection drops while a page is open. Chrome's own
# offline switch drives it, so these cover the real browser events.
class ConnectionStatusTest < ApplicationSystemTestCase
  OFFLINE = "You're offline. Changes you make now won't be saved."
  ONLINE = "You're back online."

  setup do
    sign_in_as users(:one)
    visit board_path(boards(:one))
    assert_no_text OFFLINE
  end

  # The browser is shared by every test, so never leave it offline.
  teardown { go_online }

  test "losing the connection says so, and says when it's back" do
    go_offline
    assert_text OFFLINE
    assert_no_text ONLINE

    go_online
    assert_text ONLINE
    assert_no_text OFFLINE
  end

  test "Reload fetches the page again" do
    go_offline
    assert_text OFFLINE
    go_online
    page.execute_script("window.notReloaded = true")

    click_button "Reload"

    assert_no_text ONLINE
    assert_nil page.evaluate_script("window.notReloaded")
  end

  test "a dismissed notice comes back the next time the connection drops" do
    go_offline
    find("[data-connection-status-target='offline'] [aria-label='Dismiss']").click
    assert_no_text OFFLINE

    go_online
    assert_text ONLINE
    go_offline
    assert_text OFFLINE
  end

  # The composer closes on any click outside itself, and the notice is outside.
  test "dismissing the notice keeps a half-typed card title" do
    list = lists(:one)
    verified_interaction("open the composer", effect: -> { has_selector?("#list_#{list.id}_new_card textarea") }) do
      find("#list_#{list.id}_new_card a", text: "Add a card").click
    end
    find("#list_#{list.id}_new_card textarea").send_keys("Half typed")

    go_offline
    find("[data-connection-status-target='offline'] [aria-label='Dismiss']").click

    assert_no_text OFFLINE
    assert_equal "Half typed", find("#list_#{list.id}_new_card textarea").value
  end

  # A page the browser kept whole for the Back button gets no online event for
  # what happened while it was away.
  test "going back to a kept page refreshes the notice" do
    go_offline
    assert_text OFFLINE

    page.execute_script(<<~JS)
      Object.defineProperty(navigator, "onLine", { get: () => true })
      window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }))
    JS

    assert_no_text OFFLINE
  end

  # The notice suggests a reload, so what failed to send has to survive one.
  test "a comment sent while offline is still there after a reload" do
    visit card_path(cards(:one))
    box = find("textarea[name='comment[content]']")
    box.click
    box.send_keys "Written offline"
    go_offline
    assert_text OFFLINE
    box.send_keys [:control, :enter]
    assert_eventually(message: "no draft was kept") { comment_draft == "Written offline" }

    go_online
    click_button "Reload"

    assert_no_text ONLINE
    assert_field "comment[content]", with: "Written offline"
  end

  test "a description saved while offline is kept as a draft" do
    visit card_path(cards(:one))
    find("a[href='#{edit_description_card_path(cards(:one))}']", match: :first).click
    find(".ProseMirror").send_keys " plus this"
    go_offline
    assert_text OFFLINE

    click_button "Save"

    assert_eventually(message: "no draft was kept") { draft("card-description-draft").to_s.include?("plus this") }
  end

  private

  def comment_draft = draft("card-comment-draft")

  def draft(kind)
    page.evaluate_script("localStorage.getItem('#{kind}:#{users(:one).id}:#{cards(:one).id}')")
  end
end
