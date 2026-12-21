require "application_system_test_case"

# Trello folds a long card description behind "Show more".
class CardDescriptionShowMoreTest < ApplicationSystemTestCase
  setup { sign_in_as users(:one) }

  test "a long description folds behind Show more, and Show less folds it again" do
    card = lists(:one).cards.create!(title: "Long", description: (1..40).map { |n| "<p>Paragraph #{n}</p>" }.join)
    visit card_path(card)

    content = find("[data-show-more-target='content']")
    assert_operator content.evaluate_script("this.scrollHeight"), :>, content.evaluate_script("this.clientHeight")

    click_button "Show more"
    assert_button "Show less"
    assert_equal content.evaluate_script("this.scrollHeight"), content.evaluate_script("this.clientHeight")

    click_button "Show less"
    assert_button "Show more"
    # The fold is not the editor: the description stayed in read mode.
    assert_selector "[data-show-more-target='content']"
  end

  test "a short description has no Show more" do
    card = lists(:one).cards.create!(title: "Short", description: "<p>Just a line</p>")
    visit card_path(card)

    assert_text "Just a line"
    assert_no_button "Show more"
  end
end
