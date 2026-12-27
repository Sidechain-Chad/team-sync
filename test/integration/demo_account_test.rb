require "test_helper"

# The live demo's login is published in the README, so whoever uses it must not
# be able to lock out everyone after them.
class DemoAccountTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @demo = User.create!(email: "demo@example.com", password: "password")
    @board = @demo.boards.create!(name: "Demo board")
    sign_in @demo
  end

  test "it can't be deactivated" do
    patch account_deactivate_url

    assert_redirected_to account_settings_url
    assert_not @demo.reload.deactivated?
  end

  test "it can't be deleted, which would take its boards too" do
    delete user_registration_url

    assert_redirected_to account_settings_url
    assert Board.exists?(@board.id)
    assert User.exists?(@demo.id)
  end

  test "its email and password can't be changed" do
    put user_registration_url, params: { user: {
      email: "mine@example.com", password: "changed1", password_confirmation: "changed1", current_password: "password"
    } }

    assert_redirected_to account_settings_url
    assert_equal "demo@example.com", @demo.reload.email
    assert @demo.valid_password?("password")
  end

  test "settings explains instead of offering what won't work" do
    get account_settings_url

    assert_select "form[action='#{account_deactivate_path}']", count: 0
    assert_select "a[href='#{edit_user_registration_path}']", count: 0
    assert_match "shared demo account", response.body
  end

  # The other seeded people have the same published password.
  test "every seeded login is covered" do
    seeded = Rails.root.join("db/seeds.rb").read.scan(/User\.create!\(email: "([^"]+)"/).flatten

    assert_equal seeded.sort, User::DEMO_EMAILS.sort
  end

  test "ordinary accounts keep these controls" do
    sign_in users(:one)
    get account_settings_url
    assert_select "form[action='#{account_deactivate_path}']"

    get edit_user_registration_url
    assert_response :success
  end
end
