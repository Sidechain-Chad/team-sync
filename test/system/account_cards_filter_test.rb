require "application_system_test_case"

# The account Cards page's "Filter cards", held to Trello (trello.com, 2026-12-18):
# keyword (focused), card status, due date buckets, board, recent activity,
# and Clear filters. OR within a group, AND across groups.
class AccountCardsFilterTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    @done = lists(:one).cards.create!(title: "Ship the release notes", completed: true, due_date: 1.day.from_now)
    @open = lists(:one).cards.create!(title: "Draft the roadmap")
    [@done, @open].each { |c| c.members << @user }

    sign_in_as @user
    visit account_cards_path
  end

  test "keyword, status and due filters narrow the list; Clear filters restores it" do
    click_button "Filter cards"
    keyword = find("input[placeholder='Enter a keyword…']")
    assert_equal keyword, page.active_element

    keyword.send_keys "roadmap"
    assert_text "Draft the roadmap"
    assert_no_text "Ship the release notes"

    keyword.send_keys [:control, "a"], :backspace
    check "Marked as complete"
    assert_text "Ship the release notes"
    assert_no_text "Draft the roadmap"

    uncheck "Marked as complete"
    check "No dates"
    assert_text "Draft the roadmap"
    assert_no_text "Ship the release notes"

    click_button "Clear filters"
    assert_text "Draft the roadmap"
    assert_text "Ship the release notes"
  end

  test "Due in the next day picks up a card due tomorrow" do
    click_button "Filter cards"
    check "Due in the next day"

    assert_text "Ship the release notes"
    assert_no_text "Draft the roadmap"
  end

  test "Overdue leaves out cards that are done, and an empty result says so" do
    late = lists(:one).cards.create!(title: "Late and open", due_date: 2.days.ago)
    done = lists(:one).cards.create!(title: "Late but done", due_date: 2.days.ago, completed: true)
    [late, done].each { |c| c.members << @user }
    visit account_cards_path
    assert_no_text "No cards match these filters"

    click_button "Filter cards"
    check "Overdue"
    assert_text "Late and open"
    assert_no_text "Late but done"

    find("input[placeholder='Enter a keyword…']").send_keys "nothing has this"
    assert_text "No cards match these filters"

    click_button "Clear filters"
    assert_text "Late but done"
    assert_no_text "No cards match these filters"
  end
end
