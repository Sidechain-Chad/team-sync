require "application_system_test_case"

# Trello: every comment has a link of its own, and opening it shows that comment.
class CommentLinkTest < ApplicationSystemTestCase
  setup do
    @card = lists(:one).cards.create!(title: "Talk")
    @comment = @card.comments.create!(user: users(:one), content: "Look at this one")
    sign_in_as users(:one)
  end

  test "Copy link copies the card's address with the comment on the end" do
    visit card_path(@card)
    # Hover-revealed, like the reaction button (comment_reactions_test reaches it the same way).
    within("#comment_#{@comment.id}") do
      # Caught as a click with no effect (2026-12-26 stress run), so it goes
      # through verified_interaction, whose report says where a missed click
      # landed.
      verified_interaction("copy the comment's link", effect: -> { has_button?("Link copied", wait: 0) }) do
        find("button", text: "Copy link", visible: :all).click
      end
      assert_button "Link copied"
      assert_selector "[data-copied$='/cards/#{@card.to_param}#comment_#{@comment.id}']"
    end
  end

  # Tapping doesn't count as pointing at it, or always leave it focused.
  test "it says the link was copied for a moment, then hides again" do
    visit card_path(@card)
    shown = ->(selector) { evaluate_script("getComputedStyle(document.querySelector('#comment_#{@comment.id} #{selector}')).opacity") }
    copy, label = "[data-controller=clipboard-button]", "[data-clipboard-button-target=label]"
    assert_selector "#comment_#{@comment.id}"
    assert_equal %w[0 0], [shown.(copy), shown.(label)]

    execute_script("document.querySelector('#comment_#{@comment.id} #{copy}').click()") # without focusing it
    assert_equal %w[1 1], [shown.(copy), shown.(label)]
    assert_eventually(message: "still showing") { [shown.(copy), shown.(label)] == %w[0 0] }
  end

  test "opening a comment's link opens the card with that comment highlighted" do
    visit card_path(@card, anchor: "comment_#{@comment.id}")
    assert_selector "#comment_#{@comment.id}.bg-brand-100"
  end
end
