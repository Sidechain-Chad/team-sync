require "test_helper"

# The favicon set and the installable app: static files in public/, which
# nothing else loads or checks. (They were empty placeholders until 2026-12.)
class PwaTest < ActionDispatch::IntegrationTest
  PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b

  test "every page links the icons and the manifest" do
    get new_user_session_url

    assert_select "link[rel=icon][href='/favicon.ico'][sizes='32x32']"
    assert_select "link[rel=icon][href='/icon.svg'][type='image/svg+xml']"
    assert_select "link[rel='apple-touch-icon'][href='/apple-touch-icon.png']"
    assert_select "link[rel=manifest][href='/manifest.json']"
    assert_select "meta[name='theme-color'][content='#{manifest["theme_color"]}']"
  end

  test "the manifest makes the app installable" do
    assert_equal "TeamSync", manifest["name"]
    assert_equal "standalone", manifest["display"]
    assert_equal "/", manifest["start_url"]
    assert_equal %w[192x192 512x512], sizes_for("any")
    assert_equal %w[512x512], sizes_for("maskable")
  end

  test "each icon exists at the size it claims" do
    manifest["icons"].each do |icon|
      assert_equal icon["sizes"], png_size(icon["src"]), icon["src"]
    end
    assert_equal "180x180", png_size("/apple-touch-icon.png")
    assert_equal "180x180", png_size("/apple-touch-icon-precomposed.png")
    assert_equal "\x00\x00\x01\x00".b, public_file("/favicon.ico").binread(4), "favicon.ico isn't an ICO file"
    assert_match(/<svg/, public_file("/icon.svg").read)
  end

  # The theme colour is written out by hand in three places that can't read a
  # CSS token: the browser's bar has to match the app's own nav bar.
  test "the browser bar colour is the nav bar's" do
    css = Rails.root.join("app/assets/tailwind/application.css").read
    assert_equal css[/--color-nav-bg:\s*(#\h{6})/, 1], manifest["theme_color"]
    assert_includes public_file("/offline.html").read, %(name="theme-color" content="#{manifest["theme_color"]}")
  end

  # Boards are private and change live, so a stored copy could show someone
  # else's data after a sign-out, or an old board as if it were current.
  test "the service worker stores nothing but the offline page" do
    worker = public_file("/service-worker.js").read

    assert_equal ["/offline.html"], worker.scan(%r{"(/[^"]*)"}).flatten.uniq
    assert_no_match(/cache\.put|\.addAll/, worker)
  end

  test "the offline page needs nothing from the network" do
    page = public_file("/offline.html").read
    assert_no_match(/<link|src=|url\(/, page)
  end

  private

  def manifest
    @manifest ||= JSON.parse(public_file("/manifest.json").read)
  end

  def sizes_for(purpose)
    manifest["icons"].select { |icon| icon["purpose"] == purpose }.map { |icon| icon["sizes"] }
  end

  def public_file(path)
    Rails.public_path.join(path.delete_prefix("/"))
  end

  def png_size(path)
    header = public_file(path).binread(24)
    assert_equal PNG_SIGNATURE, header[0, 8], "#{path} isn't a PNG"
    header[16, 8].unpack("NN").join("x")
  end
end
