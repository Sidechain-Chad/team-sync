class AttachmentsController < ApplicationController
  include BroadcastsCardUpdates

  before_action :authenticate_user!

  def create
    @card = current_user.all_cards.find(params[:card_id])
    result = CardAttachmentService.new(card: @card, user: current_user, files: [params[:file]]).call

    if result.success?
      @card.attachments.reload
      broadcast_card_update

      @card.subscribers.each do |subscriber|
        Notification.deliver(recipient: subscriber, actor: current_user, notifiable: @card, action: "attachment_added")
      end

      # Return the URL of the freshly-attached file so the editor can insert it.
      attachment = result.attachments.first
      render json: { url: url_for(attachment), filename: attachment.filename.to_s }
    else
      render json: { error: result.error }, status: :unprocessable_entity
    end
  end

  # Trello's Make cover / Remove cover. Re-renders the modal (the attachment
  # list shows which image is the cover) and broadcasts the tile, whose cover
  # image changes for everyone.
  def make_cover
    @card = current_user.all_cards.find(params[:card_id])
    attachment = @card.attachments.find(params[:id])
    @card.update!(cover_attachment_id: attachment.id, cover_removed: false, cover_color: nil) if attachment.image?
    cover_changed
  end

  def remove_cover
    @card = current_user.all_cards.find(params[:card_id])
    @card.attachments.find(params[:id]) # scope check: it must be this card's
    @card.update!(cover_attachment_id: nil, cover_removed: true, cover_color: nil)
    cover_changed
  end

  # Trello's attachment Edit: rename the file. The name lives on the blob, and
  # Card#copy_to shares blobs between a card and its copies, so renaming a
  # shared blob in place would rename the file on the other cards too. A
  # shared one is copied to a blob of this attachment's own first (the bytes
  # are re-uploaded; this only happens for files that were copied with a card).
  def update
    @card = current_user.all_cards.find(params[:card_id])
    @attachment = @card.attachments.find(params[:id])
    name = params[:filename].to_s.strip

    if name.blank?
      return render turbo_stream: turbo_stream.replace(helpers.dom_id(@attachment), partial: "cards/attachment",
                                                         locals: { card: @card, attachment: @attachment, cover: @card.cover_image, error: "Give the file a name." }),
                    status: :unprocessable_entity
    end

    rename_attachment!(@attachment, name)

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(helpers.dom_id(@attachment), partial: "cards/attachment",
                                                  locals: { card: @card, attachment: @attachment, cover: @card.cover_image })
      end
      format.html { redirect_to card_path(@card), status: :see_other }
    end
  end

  def destroy
    # Scope through current_user.all_cards so users can't pass an
    # attachment id from a different user's board.
    @card = current_user.all_cards.find(params[:card_id])
    @attachment = @card.attachments.find(params[:id])

    @attachment.purge_later # async — doesn't block the response on Cloudinary delete

    # Load-bearing: purge_later deletes the attachment row synchronously and only
    # queues the BLOB purge, so the DB is already correct — but @card.attachments
    # was cached by the .find above, and without dropping that cache the
    # re-rendered tile would cheerfully show the cover that was just removed.
    @card.attachments.reload
    broadcast_card_update

    respond_to do |format|
      # Turbo stream: remove the attachment row from the modal in place
      format.turbo_stream do
        render turbo_stream: turbo_stream.remove(helpers.dom_id(@attachment))
      end
      # HTML fallback: redirect to the board (NOT to @card, which is frame-only)
      format.html { redirect_to @card.list.board, status: :see_other }
    end
  end

  # broadcast_card_update comes from BroadcastsCardUpdates. A cover is the most
  # visually obvious thing on a tile, so a stale one is the most obvious possible
  # divergence between two viewers.
  #
  # Broadcasts for NON-images too: Card#cover_image skips them, but cards/_card
  # also renders a paperclip badge with attachments.size, which every file type
  # changes.
  #
  # No double render: neither action's own response includes the board tile
  # (#create returns JSON for the tiptap editor, #destroy removes one attachment
  # row).
  private

  def rename_attachment!(attachment, name)
    blob = attachment.blob
    if ActiveStorage::Attachment.where(blob_id: blob.id).where.not(id: attachment.id).exists?
      own = blob.open do |file|
        ActiveStorage::Blob.create_and_upload!(io: file, filename: name, content_type: blob.content_type,
                                               metadata: blob.metadata, service_name: blob.service_name)
      end
      attachment.update!(blob: own)
    else
      blob.update!(filename: name)
    end
  end

  def cover_changed
    broadcast_card_update
    reload_card_for_modal!
    render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
  end

  # Same eager load as CardsController#reload_card_for_modal! — the modal
  # template needs the card's board, labels, members, checklists and feed.
  def reload_card_for_modal!
    @card = current_user.all_cards
                        .includes(:labels, { members: { avatar_attachment: :blob } },
                                  { list: { board: [:labels, { members: { avatar_attachment: :blob } }, { user: { avatar_attachment: :blob } }] } },
                                  { checklists: :checklist_items },
                                  { comments: [{ user: { avatar_attachment: :blob } }, { reactions: :user }] },
                                  { activities: { user: { avatar_attachment: :blob } } })
                        .find(@card.id)
    @feed = (@card.comments + @card.activities).sort_by(&:created_at).reverse
  end
end
