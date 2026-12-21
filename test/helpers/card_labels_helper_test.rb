require "test_helper"

class CardLabelsHelperTest < ActionView::TestCase
  # Colorblind friendly mode (Trello's Settings > Accessibility) draws its
  # patterns off one hook class per colour, so every surface that shows a
  # label colour through this helper gets the pattern with no extra markup.
  test "every label colour carries its own colorblind pattern hook class" do
    Label::COLORS.each do |color|
      assert_includes label_solid_class(color).split, "label-color-#{color}"
    end
  end

  test "the pattern hooks are distinct and each has a rule in the stylesheet" do
    css = Rails.root.join("app/assets/tailwind/application.css").read

    Label::COLORS.each do |color|
      assert_match(/\[data-colorblind\]\s+\.label-color-#{color}\s*\{/, css, "no colorblind pattern for #{color}")
    end
  end
end
