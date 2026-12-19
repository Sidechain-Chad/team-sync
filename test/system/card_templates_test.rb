require "application_system_test_case"

# Trello's card templates, end to end.
class CardTemplatesSystemTest < ApplicationSystemTestCase
  setup do
    @board = boards(:one)
    @list = lists(:one)
    @template = @list.cards.create!(title: "Bug report")
    @template.checklists.create!(title: "Triage").checklist_items.create!(content: "Reproduce it")
    sign_in_as users(:one)
  end

  test "Make template from the card's actions shows the template banner" do
    visit card_path(@template)
    verified_interaction("open the card actions", effect: -> { has_button?("Make template") }) do
      find("button[aria-label='Card actions']").click
    end
    click_button "Make template"

    assert_text "This is a Template card."
    assert @template.reload.template?
  end

  test "Create from template in a list makes a card from it" do
    @template.update!(template: true)
    visit board_path(@board)

    within("#list_#{@list.id}_new_card") do
      verified_interaction("open Card templates", effect: -> { has_selector?("summary", text: "Bug report") }) do
        find("button[aria-label='Create from template']").click
      end
      find("summary", text: "Bug report").click
      fill_in "Title", with: "Bug: checkout spins"
      click_button "Create card"
    end

    assert_eventually(message: "card never created") { @list.cards.exists?(title: "Bug: checkout spins") }
    created = @list.cards.find_by!(title: "Bug: checkout spins")
    assert_not created.template?
    assert_equal ["Reproduce it"], created.checklists.first.checklist_items.map(&:content)
    assert_no_selector "[data-modal-target='dialog']" # stays on the board
  end

  test "the banner's Create card from template opens the copy form" do
    @template.update!(template: true)
    visit card_path(@template)

    verified_interaction("open the copy form from the banner", effect: -> { has_selector?("[data-card-actions-menu-target='form']", visible: true) }) do
      click_button "Create card from template"
    end
  end
end
