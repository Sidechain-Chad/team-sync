# Trello's link attachments. Both actions re-render the card modal (the
# Attachments section lists links with files) and broadcast the tile, whose
# paperclip count includes links.
class CardLinksController < ApplicationController
  include BroadcastsCardUpdates

  before_action :authenticate_user!
  before_action :set_card

  def create
    link = @card.links.new(link_params.merge(user: current_user))

    if link.save
      @card.log_activity(current_user, "added_attachment", link.display_name)
      changed
    else
      # 200 + flash, like the other modal forms: a 4xx stream response to a
      # frame-targeted submission isn't applied, and the user would see nothing.
      flash.now[:alert] = link.errors.full_messages.to_sentence
      render turbo_stream: turbo_stream.replace("flash", partial: "shared/flash")
    end
  end

  def destroy
    @card.links.find(params[:id]).destroy!
    changed
  end

  private

  def set_card
    @card = current_user.all_cards.find(params[:card_id])
  end

  def link_params
    params.require(:card_link).permit(:url, :title)
  end

  def changed
    broadcast_card_update
    reload_card_for_modal!
    render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
  end

  # Same eager load as CardsController#reload_card_for_modal!.
  def reload_card_for_modal!
    @card = current_user.all_cards
                        .includes(:labels, :links, { members: { avatar_attachment: :blob } },
                                  { list: { board: [:labels, { members: { avatar_attachment: :blob } }, { user: { avatar_attachment: :blob } }] } },
                                  { checklists: :checklist_items },
                                  { comments: [{ user: { avatar_attachment: :blob } }, { reactions: :user }] },
                                  { activities: { user: { avatar_attachment: :blob } } })
                        .find(@card.id)
    @feed = (@card.comments + @card.activities).sort_by(&:created_at).reverse
  end
end
