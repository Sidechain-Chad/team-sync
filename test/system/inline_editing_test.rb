require "application_system_test_case"

# Trello lets you edit, in place: a checklist's title, a checklist item's
# text, and your own comments (shown "(edited)" afterwards). TeamSync had none
# of the three. Same inline-edit rules as card and list titles: Enter saves,
# clicking away saves, Escape discards. A comment is multi-line, so as in
# Trello it saves with Ctrl+Enter (or Save).
class InlineEditingTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @card  = lists(:one).cards.create!(title: "Edit things here")
    @checklist = @card.checklists.create!(title: "Checklist")
    @item = @checklist.checklist_items.create!(content: "First step")
    @comment = @card.comments.create!(content: "Original remark", user: users(:one))

    sign_in_as users(:one)
    visit board_path(@board)
    verified_interaction("open the card modal", effect: -> { has_selector?("[data-modal-target='dialog']") }) do
      find("#card_#{@card.id} a[data-turbo-frame='modal']", match: :first).click
    end
  end

  test "a checklist title renames in place; Escape discards" do
    edit_link = find("#title_checklist_#{@checklist.id} a", text: "Checklist")
    edit_link.click
    field = find("#title_checklist_#{@checklist.id} input[name='checklist[title]']")
    field.send_keys [:control, "a"], "Launch steps", :enter

    assert_selector "#title_checklist_#{@checklist.id} a", text: "Launch steps"
    assert_equal "Launch steps", @checklist.reload.title

    find("#title_checklist_#{@checklist.id} a").click
    find("#title_checklist_#{@checklist.id} input").send_keys [:control, "a"], "Never mind"
    press_escape
    assert_selector "#title_checklist_#{@checklist.id} a", text: "Launch steps"
    assert_selector "[data-modal-target='dialog']"
    assert_equal "Launch steps", @checklist.reload.title
  end

  test "a checklist item's text edits in place" do
    find("#checklist_item_#{@item.id} a", text: "First step").click
    field = find("#checklist_item_#{@item.id} input[name='checklist_item[content]']")
    field.send_keys [:control, "a"], "Write the launch post", :enter

    assert_selector "#checklist_item_#{@item.id}", text: "Write the launch post"
    assert_equal "Write the launch post", @item.reload.content
  end

  test "your own comment edits in place and is marked edited" do
    within("#comment_#{@comment.id}") { click_on "Edit" }

    box = find("#comment_#{@comment.id} textarea[name='comment[content]']")
    assert_equal "Original remark", box.value
    box.send_keys [:control, "a"], "Better remark", [:control, :enter]

    within("#comment_#{@comment.id}") do
      assert_text "Better remark"
      assert_text "(edited)"
    end
    assert_equal "Better remark", @comment.reload.content
  end

  test "Escape abandons a comment edit" do
    within("#comment_#{@comment.id}") { click_on "Edit" }
    find("#comment_#{@comment.id} textarea").send_keys [:control, "a"], "Scrap this"

    press_escape

    within("#comment_#{@comment.id}") { assert_text "Original remark" }
    assert_selector "[data-modal-target='dialog']"
    assert_equal "Original remark", @comment.reload.content
  end

  test "someone else's comment has no Edit or Delete" do
    BoardUser.create!(board: @board, user: users(:two))
    theirs = @card.comments.create!(content: "Not yours", user: users(:two))
    visit card_path(@card)

    within("#comment_#{theirs.id}") do
      assert_text "Not yours"
      assert_no_link "Edit"
      assert_no_link "Delete"
    end
    within("#comment_#{@comment.id}") { assert_link "Edit" }
  end

  # Escape used to save the old text back, over a rename someone else made
  # while the field was open, and log it as a rename.
  test "Escape on a rename leaves what someone else saved meanwhile alone" do
    find("#modal_title_card_#{@card.id} a").click
    find("#modal_title_card_#{@card.id} input").send_keys "typed"
    @card.update!(title: "Renamed by a colleague")

    assert_no_difference "Activity.count" do
      press_escape
      assert_selector "#modal_title_card_#{@card.id} a", text: "Edit things here"
      sleep 0.5 # a write would come after the display does
    end
    assert_equal "Renamed by a colleague", @card.reload.title
    assert_selector "[data-modal-target='dialog']"

    # The field opens again, and saves, as usual.
    find("#modal_title_card_#{@card.id} a").click
    find("#modal_title_card_#{@card.id} input").send_keys [:control, "a"], "My turn", :enter
    assert_selector "#modal_title_card_#{@card.id} a", text: "My turn"
    assert_equal "My turn", @card.reload.title
  end

  test "Escape puts every inline rename back without a request" do
    list = @card.list
    visit board_path(@board)
    {
      "#header_list_#{list.id}" => edit_list_path(list),
      "#title_board_#{@board.id}" => edit_title_board_path(@board)
    }.each do |frame, path|
      find("a[href='#{path}']", match: :first, visible: :all).execute_script("this.click()")
      field = find("#{frame} input[type='text']:focus")
      field.send_keys "never saved"
      page.execute_script("window.writes = 0; document.addEventListener('turbo:submit-start', () => window.writes++)")
      press_escape
      assert_no_selector "#{frame} input[type='text']:focus"
      assert_equal 0, page.evaluate_script("window.writes"), "Escape saved #{frame}"
    end
  end
end
