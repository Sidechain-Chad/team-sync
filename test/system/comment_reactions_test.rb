require "application_system_test_case"

# Trello's comment reactions.
class CommentReactionsTest < ApplicationSystemTestCase
  test "react to a comment, see your chip pressed, click it to take it back" do
    card = lists(:one).cards.create!(title: "Discussed")
    comment = card.comments.create!(content: "Ship on Friday?", user: users(:one))
    sign_in_as users(:one)
    visit card_path(card)

    within("#comment_#{comment.id}") do
      verified_interaction("open the reaction picker", effect: -> { has_selector?("button[aria-label='React with 🎉']") }) do
        find("button[aria-label='Add reaction']", visible: :all).click
      end
      find("button[aria-label='React with 🎉']").click
      assert_selector "button[aria-pressed='true'][data-reactor-ids='#{users(:one).id}']", text: "🎉"
    end
    assert_equal ["🎉"], comment.reactions.reload.map(&:emoji)

    within("#comment_#{comment.id}") do
      find("button[aria-pressed='true']", text: "🎉").click
      assert_no_selector "button[data-reactor-ids]"
    end
    assert_empty comment.reactions.reload
  end
end
