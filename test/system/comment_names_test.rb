require "application_system_test_case"

# Who wrote each comment, and when, above it in the card's narrow column. Copy link's
# words used to take up room there while they were hidden, which broke both in two.
class CommentNamesTest < ApplicationSystemTestCase
  NAMES = ["Grace Hopper", "Katherine Johnson", "Alexandria Montgomery-Smith"].freeze

  setup do
    @card = lists(:one).cards.create!(title: "Talk")
    NAMES.each_with_index do |name, i|
      person = User.create!(email: "person#{i}@example.com", password: "password", name: name)
      @card.comments.create!(user: person, content: "Hello")
      @card.log_activity(person, "moved", "To do to Doing")
    end
    @card.comments.first.update!(content: "Hello again", updated_at: 1.minute.from_now) # (edited)
    sign_in_as users(:one)
  end

  teardown { page.current_window.resize_to(1400, 1400) } # every test shares the window

  { "desktop" => 1100, "phone" => 375 }.each do |screen, width|
    test "names and times stay in one piece on a #{screen}" do
      page.current_window.resize_to(width, 900)
      visit card_path(@card)
      assert_text "(edited)"

      texts = evaluate_script(<<~JS)
        [...document.querySelectorAll("#activities_and_comments [data-feed-who] > span")].map((el) => ({
          text: el.textContent.trim(), height: el.parentElement.offsetHeight,
          lines: Math.round(el.getBoundingClientRect().height / parseFloat(getComputedStyle(el).lineHeight))
        }))
      JS
      assert_equal 12, texts.size # a name and a time each
      assert_empty texts.reject { |t| t["lines"] == 1 }
      # The name and time are side by side when there's room, as there is for these.
      beside = texts.select { |t| t["height"] < 25 }.map { |t| t["text"] } & NAMES
      assert_equal width > 1000 ? ["Grace Hopper", "Katherine Johnson"] : ["Grace Hopper"], beside.sort
      assert_equal 0, evaluate_script("(() => { const feed = document.getElementById('activities_and_comments'); return feed.scrollWidth - feed.clientWidth })()")
    end
  end
end
