require "test_helper"

# Trello's card templates: Make template from the card's actions, a
# "Template" badge on the tile, and "Create from template" in each list.
class CardTemplatesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @board = boards(:one)
    @list = lists(:one)
    @card = @list.cards.create!(title: "Bug report")
    sign_in @user
    get board_path(@board) # the session survives only a successful request
  end

  test "toggle_template makes a card a template and back" do
    patch toggle_template_card_path(@card), as: :turbo_stream
    assert @card.reload.template?
    assert_match "This is a Template card.", response.body

    patch toggle_template_card_path(@card), as: :turbo_stream
    assert_not @card.reload.template?
  end

  test "a template card is badged on the board" do
    @card.update!(template: true)
    get board_path(@board)
    assert_select "#card_#{@card.id} [data-template-badge]"
  end

  test "a list's templates are the board's open template cards" do
    @card.update!(template: true)
    @list.cards.create!(title: "Archived template", template: true, archived_at: Time.current)
    other_board = Board.create!(name: "Elsewhere", user: @user)
    other_board.lists.create!(name: "L").cards.create!(title: "Other board's template", template: true)

    get templates_list_path(@list)

    assert_response :success
    assert_select "summary", text: "Bug report"
    assert_select "summary", text: "Archived template", count: 0
    assert_select "summary", text: "Other board's template", count: 0
  end

  test "a card created from a template is not itself a template" do
    @card.update!(template: true)
    post copy_card_path(@card), params: { list_id: @list.id, title: "Bug: login", quiet: true }, as: :turbo_stream

    created = @list.cards.find_by!(title: "Bug: login")
    assert_not created.template?
  end

  test "templates and toggle_template are 404 on a board you can't see" do
    patch toggle_template_card_path(cards(:two)), as: :turbo_stream
    assert_response :not_found

    get templates_list_path(lists(:two))
    assert_response :not_found
  end
end
