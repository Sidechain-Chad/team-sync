require "application_system_test_case"

# Trello: a list can be collapsed to a narrow strip (name and card count),
# expanded again by clicking it, and stays collapsed on reload.
class ListCollapseTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list  = lists(:one)
    @card  = @list.cards.create!(title: "Hidden while collapsed")

    sign_in_as users(:one)
    visit board_path(@board)
    page.execute_script("localStorage.removeItem('teamsync:list-collapsed:#{@list.id}')")
    visit board_path(@board)
  end

  test "collapse, survive a reload, and expand" do
    within("#header_list_#{@list.id}") { find("button[aria-label='Collapse list']").click }

    assert_no_text "Hidden while collapsed"
    width = page.evaluate_script("document.getElementById('list_#{@list.id}').getBoundingClientRect().width")
    assert_operator width, :<, 80

    visit board_path(@board)
    assert_no_text "Hidden while collapsed"

    find("#list_#{@list.id} button[aria-label='Expand list']").click
    assert_text "Hidden while collapsed"
  end

  # The live update replaces only the header's count, which is hidden then.
  test "a collapsed list's count follows the list's count" do
    list = lists(:one)
    find("#list_#{list.id} button[aria-label='Collapse list']").click
    assert_selector "#list_#{list.id} [data-list-collapse-target='strip']", text: "2"

    list.cards.create!(title: "Added elsewhere")
    html = ApplicationController.render(partial: "lists/card_count", locals: { list: list.reload })
    page.execute_script("Turbo.renderStreamMessage(arguments[0])",
                        %(<turbo-stream action="replace" target="list_#{list.id}_card_count"><template>#{html}</template></turbo-stream>))
    assert_selector "#list_#{list.id} [data-list-collapse-target='strip']", text: "3"
  end
end
