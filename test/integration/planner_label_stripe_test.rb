require "test_helper"

class PlannerLabelStripeTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  # The stripe's class was built from the colour's name ("bg-pink-500"), and the
  # stylesheet only had five of those, so the other colours showed no stripe.
  test "the side panel's stripe is the label's own colour, whichever it is" do
    sign_in users(:one)
    list = boards(:one).lists.first
    Label::COLORS.each do |color|
      card = list.cards.create!(title: "A #{color} card", due_date: Date.current.noon)
      card.labels << boards(:one).labels.find_or_create_by!(color: color)
    end

    get planner_panel_url

    Label::COLORS.each do |color|
      row = css_select("a[data-turbo-frame=modal]").find { |link| link.text.include?("A #{color} card") }
      stripe = row.css("[data-label-stripe]").first["class"].split.grep(/\Abg-/)
      assert_equal CardLabelsHelper::LABEL_COLOR_CLASSES[color][:solid].split.grep(/\Abg-/), stripe
    end
  end
end
