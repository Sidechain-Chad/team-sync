class ChecklistItemsController < ApplicationController
  include BroadcastsCardUpdates
  include NotifiesCardCreated

  before_action :authenticate_user!
  before_action :set_checklist

  def create
    @item = @checklist.checklist_items.new(item_params)
    if @item.save
      broadcast_card_update

      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: [
            turbo_stream.append(
              helpers.dom_id(@checklist, :items),
              partial: "checklist_items/checklist_item",
              locals: { checklist_item: @item }
            ),
            turbo_stream.replace(
              helpers.dom_id(@checklist),
              partial: "checklists/checklist",
              # Trello: the Add an item field stays focused for the next item.
              # This replace re-renders it, so focus has to be put back.
              locals: { checklist: @checklist.reload, focus_new_item: true }
            )
          ]
        end
        format.html { redirect_to @checklist.card.list.board }
      end
    else
      # NOT reachable from the app's own UI today: the "Add an item" field
      # (checklists/_checklist) carries `required: true`, so the browser blocks an
      # empty submit. Fixed anyway — it's reachable one markup change away, and it
      # used to `redirect_to` the board with generic copy, throwing the user out of
      # the card modal for a validation error.
      error = @item.errors.full_messages.to_sentence

      respond_to do |format|
        # 200, not 422: this form is frame-targeted (data-turbo-frame is the
        # checklist's items frame), and Turbo drops a 4xx turbo-stream response
        # for a frame-targeted submission — the user would see nothing at all.
        # Same shape as ChecklistsController#create and CommentsController#create.
        # Only the flash: a failed create replaced nothing, so there is nothing to
        # revert, and re-rendering would discard what the user typed.
        format.turbo_stream do
          flash.now[:alert] = error
          render turbo_stream: turbo_stream.replace("flash", partial: "shared/flash")
        end

        # Non-Turbo fallback — redirect rather than a 422 form re-render, for the
        # same reason as ChecklistsController#create: there's no template to
        # re-render, and a bare 422 is a blank page. Message from the model.
        format.html { redirect_to @checklist.card.list.board, alert: error }
      end
    end
  end

  # Inline edit of an item's text (Trello: click the item).
  def edit
    @item = @checklist.checklist_items.find(params[:id])
  end

  def update
    @item = @checklist.checklist_items.find(params[:id])
    was_completed = @item.completed
    
    if @item.update(item_params)
      if !was_completed && @item.completed
        @checklist.card.log_activity(current_user, "completed_checklist_item", @item.content)
      end
    else
      # Only reachable from the text edit (a blank item). Re-read so the row
      # renders the item as it stands rather than the rejected blank.
      flash.now[:alert] = @item.errors.full_messages.to_sentence
      @item.reload
    end

    # After the update, never before: a broadcast that fires with pre-mutation
    # state is a passing-but-wrong broadcast.
    broadcast_card_update

    respond_to do |format|
      format.turbo_stream do
        # Replace both the item (for the strikethrough style) and the
        # parent checklist (for the progress bar update).
        streams = [
          turbo_stream.replace(
            helpers.dom_id(@item),
            partial: "checklist_items/checklist_item",
            locals: { checklist_item: @item }
          ),
          turbo_stream.replace(
            helpers.dom_id(@checklist),
            partial: "checklists/checklist",
            locals: { checklist: @checklist.reload }
          )
        ]
        streams << turbo_stream.replace("flash", partial: "shared/flash") if flash.now[:alert]
        render turbo_stream: streams
      end
      format.html { redirect_to @checklist.card.list.board }
    end
  end

  # Trello's "Convert to card": the item becomes a card at the bottom of the
  # same list and leaves the checklist. The new tile and the list's count
  # reach every viewer by broadcast, as a card added from the composer does;
  # the source tile's checklist badge by broadcast_card_update. Watchers of the
  # board or list hear about it, as with any new card.
  #
  # Not on an archived list, which takes no new cards (see CardsController#new):
  # the item would leave the checklist for a card nobody can see.
  def convert
    @item = @checklist.checklist_items.find(params[:id])
    list = @card.list

    if list.archived?
      flash.now[:alert] = "\"#{list.name}\" is archived. Send the list back to the board first, then convert this item."
      return render turbo_stream: turbo_stream.replace("flash", partial: "shared/flash")
    end

    new_card = nil
    Card.transaction do
      new_card = list.cards.create!(title: @item.content)
      new_card.log_activity(current_user, "created", list.name)
      @item.destroy!
    end
    notify_card_created(new_card, list)

    Turbo::StreamsChannel.broadcast_before_to(list.board, target: "list_#{list.id}_new_card",
                                              partial: "cards/card", locals: { card: new_card })
    Turbo::StreamsChannel.broadcast_replace_to(list.board, target: "list_#{list.id}_card_count",
                                               partial: "lists/card_count", locals: { list: list.reload })
    broadcast_card_update

    render turbo_stream: turbo_stream.replace(helpers.dom_id(@checklist), partial: "checklists/checklist",
                                              locals: { checklist: @checklist.reload })
  end

  def destroy
    @item = @checklist.checklist_items.find(params[:id])
    @item.destroy

    broadcast_card_update

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: [
          turbo_stream.remove(helpers.dom_id(@item)),
          turbo_stream.replace(
            helpers.dom_id(@checklist),
            partial: "checklists/checklist",
            locals: { checklist: @checklist.reload }
          )
        ]
      end
      format.html { redirect_to @checklist.card.list.board }
    end
  end

  private

  # broadcast_card_update (BroadcastsCardUpdates) needs @card. It comes from the
  # checklist, NOT from params[:card_id]: the card id in the path is never
  # validated against the checklist, so trusting it would let a mismatched id
  # aim the broadcast at the wrong board's stream.
  #
  # No double render on any of the three actions: their own turbo_stream
  # responses target checklist_item_<id> and checklist_<id> — modal-internal ids,
  # never the card tile.
  def set_checklist
    @checklist = current_user.all_checklists.find(params[:checklist_id])
    @card = @checklist.card
  end

  def item_params
    params.require(:checklist_item).permit(:content, :completed, :position)
  end
end
