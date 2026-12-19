require "test_helper"

# Trello's Attach popover also takes a link: a URL with optional display text,
# listed with the card's attachments and counted in the tile's paperclip.
class CardLinkTest < ActiveSupport::TestCase
  setup { @card = cards(:one) }

  test "a link needs an http(s) URL" do
    assert @card.links.new(url: "https://example.com/spec", user: users(:one)).valid?
    assert_not @card.links.new(url: "javascript:alert(1)", user: users(:one)).valid?
    assert_not @card.links.new(url: "ftp://example.com", user: users(:one)).valid?
    assert_not @card.links.new(url: "", user: users(:one)).valid?
  end

  test "a bare domain gets https:// added" do
    link = @card.links.create!(url: "example.com/spec", user: users(:one))
    assert_equal "https://example.com/spec", link.url
  end

  test "the display name is the title, else the URL without its scheme" do
    assert_equal "Spec", @card.links.new(url: "https://example.com/spec", title: "Spec").display_name
    assert_equal "example.com/spec", @card.links.new(url: "https://example.com/spec").display_name
  end

  test "links are counted on the card without a query" do
    @card.links.create!(url: "https://example.com", user: users(:one))
    assert_equal 1, @card.reload.links_count
  end

  test "copying a card copies its links" do
    @card.links.create!(url: "https://example.com", title: "Ex", user: users(:one))
    copy = @card.copy_to(list: @card.list, title: "Copy", user: users(:one))
    assert_equal [["https://example.com", "Ex"]], copy.links.map { |l| [l.url, l.title] }
  end
end
