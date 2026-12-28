class CardsController < ApplicationController
  include BroadcastsCardUpdates
  include BoardPage
  include NotifiesCardCreated

  before_action :authenticate_user!
  # Watching is only about the person doing it, so it works on a closed board.
  skip_before_action :refuse_changes_to_closed_board, only: :toggle_watch
  before_action :set_card, only: [:show, :edit, :update, :destroy, :move, :copy, :edit_description, :update_description, :edit_title, :update_title, :archive, :unarchive, :toggle_complete, :toggle_watch, :quick_edit, :cover, :toggle_template]

  def show
    # Eager-load everything the card modal needs
    @card = current_user.all_cards
                        .includes(
                          :labels, :links,
                          { members: { avatar_attachment: :blob } },
                          { list: { board: [:labels, { members: { avatar_attachment: :blob } }, { user: { avatar_attachment: :blob } }] } },
                          { checklists: :checklist_items },
                          { comments: [{ user: { avatar_attachment: :blob } }, { reactions: :user }] },
                          { activities: { user: { avatar_attachment: :blob } } }
                        )
                        .find(params[:id])

    resolve_return_to!

    # Opened directly (address bar, shared link, reload, Back/Forward without
    # a cached page) rather than into the modal frame: answer with the card's
    # BOARD page, whose layout modal frame then loads this same URL as a frame
    # request. Trello: a card URL always shows the card over its board. It
    # used to render the modal over an empty page.
    unless turbo_frame_request?
      prepare_board_page(@card.list.board)
      @open_card_src = card_path(@card, request.query_parameters.slice("return_to", "sort"))
      return render "boards/show"
    end

    @feed = (@card.comments + @card.activities).sort_by(&:created_at).reverse
  end

  def edit
  end

  # Trello's Cover popover: a colour cover (one of the label colours), or
  # remove the cover altogether. Image covers are Make cover on attachments.
  def cover
    if params[:remove].present?
      @card.update!(cover_color: nil, cover_attachment_id: nil, cover_removed: true)
    elsif Label::COLORS.include?(params[:color])
      @card.update!(cover_color: params[:color], cover_removed: false)
    end

    broadcast_card_update
    reload_card_for_modal!
    render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
  end

  # Trello's Make template / Remove template (card actions menu). A template
  # is badged on its tile and offered by each list's Create from template.
  def toggle_template
    @card.update!(template: !@card.template?)
    broadcast_card_update
    reload_card_for_modal!
    render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
  end

  # Trello's quick card editor, loaded into the board page's quick_edit frame
  # from the tile's pencil (or `e`).
  def quick_edit
  end

  # Active lists only, here and in #create: a tab that missed the archive
  # broadcast can still show an archived list, and a card saved there would
  # vanish from the board for everyone (see board_scoped_list).
  def new
    @list = current_user.all_lists.active.find(params[:list_id])
    @card = @list.cards.build
  end

  def create
    @list = current_user.all_lists.active.find(params[:list_id])
    @card = card_already_created
    return answer_repeated_create if @card

    # The gap inserter (gap_insert_controller.js) submits an explicit
    # position — the position of the card that ends up BELOW the new one.
    # Pulled out before building so acts_as_list's normal "add to bottom"
    # create callback runs first; inserting mid-list is then a follow-up
    # #insert_at, same as any other card move.
    requested_position = card_params[:position]
    # Trello: "@Member" / "#Label" typed into the composer are applied to the
    # new card and dropped from its title.
    title, token_members, token_labels = extract_title_tokens(card_params[:title], @list.board)
    @card = @list.cards.build(card_params.except(:position).merge(title: title, create_key: create_key))

    begin
      # All or nothing: sent again after breaking off halfway, a card that was
      # already there would be taken as finished. (requires_new, so that losing
      # the race below still leaves a transaction to look the card up in.)
      Card.transaction(requires_new: true) do
        # One at a time per list, or two would both take the same last position.
        List.where(id: @list.id).lock("FOR NO KEY UPDATE").pick(:id)
        next unless @card.save

        @card.members << token_members if token_members.any?
        # Same notification as adding them from the Members picker
        # (CardMembersController#create); deliver skips the actor themselves.
        token_members.each do |member|
          Notification.deliver(recipient: member, actor: current_user, notifiable: @card, action: "added_to_card")
        end
        @card.labels << token_labels if token_labels.any?
        @card.log_activity(current_user, "created", @list.name)
        # One call site, whether it goes into a gap or at the bottom: a card is
        # "created" identically either way.
        notify_card_created(@card, @list)
        @card.insert_at(gap_position(requested_position, @list)) if requested_position.present?
      end
    rescue ActiveRecord::RecordNotUnique => error
      raise unless error.message.include?("index_cards_on_create_key")

      # The same card, sent again while the first was still being saved.
      @card = card_already_created
      return @card ? answer_repeated_create : head(:unprocessable_entity)
    end

    if @card.persisted?
      if requested_position.present?
        # Unlike the bottom "Add a card" flow (which only needs to append
        # for the requester), a mid-list insert shifts every card below it —
        # their data-position attributes are now stale for anyone else
        # looking at this list. Broadcasting a full list replace (the same
        # partial ListsController#move already broadcasts for reordering)
        # refreshes every viewer, including this client, since boards/show
        # subscribes to the board's stream too — so the HTTP response
        # itself has nothing left to render.
        broadcast_list_replace(@list)

        respond_to do |format|
          format.turbo_stream { head :ok }
          format.html { redirect_to @list.board }
        end
      else
        # Insertion is broadcast (see broadcast_card_insert), not rendered
        # into this response — the actor is subscribed to the same board
        # stream, so rendering it here too would double it up. The
        # turbo_stream response (cards/create.turbo_stream.erb) only resets
        # the "Add a card" trigger, which IS actor-only.
        broadcast_card_insert(@card)
        # The gap-insert branch above doesn't need this — its full list replace
        # already re-renders the pill.
        broadcast_list_card_count(@list)

        respond_to do |format|
          format.turbo_stream
          format.html { redirect_to @list.board }
        end
      end
    else
      redirect_to @list.board, alert: "Title cannot be blank."
    end
  end

  def update
    # Guard against no-op location PATCHes — if all four location fields
    # arrive blank AND the card already has no location, there's nothing
    # to do. Prevents stray clicks from triggering pointless writes.
    if location_only_blank_patch?
      respond_to do |format|
        format.turbo_stream { head :no_content }
        format.html         { redirect_to @card.list.board }
      end
      return
    end

    # list_id can be mass-assigned here (see card_params) to support moving
    # a card via the modal, but it must be resolved through the user's scope
    # and confined to the card's current board — same reasoning as #move.
    target_list = nil
    if params.dig(:card, :list_id).present?
      target_list = board_scoped_list(params[:card][:list_id])
      return head :unprocessable_entity unless target_list
    end

    old_list = @card.list

    # Detect new attachments BEFORE the update fires. We pass these to the
    # service for validation/attaching, and use the count to decide which
    # turbo_stream response to send back (full modal vs. just the due pill).
    new_attachments = Array(params.dig(:card, :attachments)).reject(&:blank?)

    # The "Move to list" control (card modal, Actions section) submits a
    # semantic top/bottom choice rather than a raw position — resolving it
    # here (against the actual target list, not whatever list was current
    # when the form was rendered) avoids the value going stale if the user
    # picks a different list than the one the position select was drawn for.
    update_attrs = card_params.except(:attachments)
    if target_list && params.dig(:card, :position).present?
      update_attrs = update_attrs.merge(position: target_list.position_for(@card, params[:card][:position]))
    end

    if @card.update(update_attrs)
      # Read now: attaching files below can save the card again.
      reordered = @card.saved_change_to_position?

      if @card.list_id != old_list.id
        @card.log_activity(current_user, "moved", "#{old_list.name} to #{@card.list.name}")
      elsif @card.saved_change_to_due_date?
        if @card.due_date.present?
          @card.log_activity(current_user, "set_due_date", @card.due_date.strftime("%b %-d"))
        else
          @card.log_activity(current_user, "removed_due_date")
        end
      elsif @card.saved_change_to_completed?
        @card.log_activity(current_user, @card.completed? ? "completed_card" : "uncompleted_card")
      elsif @card.saved_change_to_title?
        @card.log_activity(current_user, "renamed", @card.title)
      end

      # Same helper as #move — the modal's "Move to list" must notify identically.
      # Deliberately NOT extended to `renamed`: Trello doesn't notify on rename,
      # and this app's inline rename saves on blur, so it would be pure noise.
      notify_card_moved(old_list)

      # Use the service for attachments — handles validation (size + type)
      # and logs one activity entry per file.
      result = CardAttachmentService.new(card: @card, user: current_user, files: new_attachments).call

      if @card.list_id != old_list.id || reordered
        # The modal's "Move to list" control moves a card through #update, not
        # #move. A bare card replace is actively wrong here, not merely
        # incomplete: it targets the card's own dom_id, so viewers re-render it
        # in place, in the OLD list or the old spot in the same list, and it
        # never appears to move. Full list replaces (one, when it stayed in its
        # list) relocate it properly and refresh the headers (count pills
        # included), so no separate pill broadcast is needed.
        broadcast_list_replace_for(old_list, @card.list)
      else
        # Broadcast the freshly-rendered card to anyone viewing this board so
        # the preview reflects changes (location pin, attachment count, due
        # pill, title) in real time. This is the common edit path — one card
        # replace, exactly as before.
        #
        # broadcast_card_update (BroadcastsCardUpdates) — this used to be an
        # inline copy of the concern's body, byte for byte, in a controller that
        # already included the concern. Two paths that had to stay in step for no
        # reason. #toggle_complete's own broadcast stays inline on purpose: it
        # passes a just_completed local for the one-shot pop animation, and the
        # concern deliberately takes no flags (see its comment).
        broadcast_card_update
      end

      if result.success?
        # One notification per subscriber per REQUEST, not per file: the service
        # attaches every valid file in a single #attach call, so this guard is on
        # whether the request added anything at all, not a loop over new_attachments.
        if new_attachments.any?
          @card.subscribers.each do |subscriber|
            Notification.deliver(recipient: subscriber, actor: current_user, notifiable: @card, action: "attachment_added")
          end
        end

        # Decide what to send back. Modal-wide refresh is needed when
        # something *visible inside the modal body* changed — attachments,
        # location, the list (the header's list-name pill and the activity
        # feed both need to reflect a move) or the place in it (the Move
        # popover shows it). Otherwise the cheap due-pill stream is enough.
        modal_refresh_needed = new_attachments.any? || reordered ||
          @card.saved_change_to_latitude? ||
          @card.saved_change_to_longitude? ||
          @card.saved_change_to_location_name? ||
          @card.saved_change_to_list_id?

        respond_to do |format|
          format.turbo_stream do
            if modal_refresh_needed
              # Re-eager-load so the cards/show template renders with fresh
              # attachments + activity entries. Replace the modal frame's
              # contents directly — no redirect, no top-level navigation,
              # no "Content missing" frame mismatch.
              reload_card_for_modal!
              render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
            else
              render turbo_stream: turbo_stream.replace(
                "card_due_pill_#{@card.id}",
                partial: "cards/due_pill_frame",
                locals: { card: @card }
              )
            end
          end
          format.html { redirect_to @card.list.board }
        end
      else
        # Service rejected the upload (file too big, type not allowed).
        # Set flash.now and re-render the modal — the inline alert slot
        # in cards/show.html.erb picks the message up and renders it
        # next to the Attachment button. Re-rendering the modal also
        # keeps the dialog open so the user can immediately try again.
        respond_to do |format|
          format.turbo_stream do
            flash.now[:alert] = result.error
            reload_card_for_modal!
            render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
          end
          format.html { redirect_to @card.list.board, alert: result.error }
        end
      end
    else
      # Same shape as the attachment-rejection branch above: flash.now plus a
      # modal re-render, which cards/show.html.erb's inline alert slot picks up.
      # (There is no cards/edit template to render — this branch was previously
      # unreachable, since title-presence was the only validation and no form
      # can submit a blank title. The start_date/due_date check makes it real.)
      error = @card.errors.full_messages.to_sentence

      respond_to do |format|
        format.turbo_stream do
          flash.now[:alert] = error
          # Re-reads from the DB, so the modal shows the card as it actually
          # stands — the rejected values are discarded, never half-applied.
          reload_card_for_modal!
          resolve_return_to!
          # Deliberately 200, not 422: the due-date form is frame-targeted
          # (data-turbo-frame="card_due_pill_X"), and Turbo does NOT apply a
          # turbo-stream response to a frame-scoped submission when the status
          # is 4xx — the error would be silently swallowed in the browser even
          # though the body is correct. Verified in-browser. Same 200 +
          # flash.now + modal-replace shape the attachment-rejection branch
          # above already uses for a rejected card update.
          render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
        end
        format.html { redirect_to @card.list.board, alert: error }
      end
    end
  end

  def destroy
    @board = @card.list.board
    list = @card.list
    @card.destroy

    # Hard delete takes the tile off every viewer's board, and drops the
    # list's active-card count too.
    Turbo::StreamsChannel.broadcast_remove_to(@board, target: @card)
    broadcast_list_card_count(list)

    # If the request came from the archive page, return there.
    # Otherwise back to the board.
    # params[:from_archive]: the Archived items panel, a frame on the board
    # page (so its referer is the board, not /archive).
    if params[:from_archive].present? || request.referer&.include?("/archive")
      redirect_to archive_board_path(@board), status: :see_other
    else
      redirect_to @board, status: :see_other
    end
  end

  def move
    # drag_controller.js PATCHes JSON with the position/list_id nested
    # under "card" (matching card_params' shape), not at the top level.
    target_list = board_scoped_list(move_params[:list_id])
    return head :unprocessable_entity unless target_list

    old_list = @card.list

    # The position is the card's place on screen: 1-based (the JS already
    # converts from Sortable's 0-based index, so no +1 here), or "top" /
    # "bottom" from the keyboard. List#position_for allows for archived cards.
    if @card.update(list_id: target_list.id, position: target_list.position_for(@card, move_params[:position]))
      # Matches #update's activity logging for a list change — without
      # this, a drag-and-drop move was invisible in the activity feed
      # while the same move made via the "Move to list" menu was visible.
      if @card.saved_change_to_list_id?
        @card.log_activity(current_user, "moved", "#{old_list.name} to #{@card.list.name}")
      end

      # No-op for a within-list reorder — the guard is inside the helper.
      notify_card_moved(old_list)

      # Make the drag live for everyone else. Before this, #move broadcast
      # nothing at all, so another viewer saw neither the card leaving its old
      # list nor arriving in the new one until they reloaded — and once the
      # count pill started broadcasting, a destination could read "3/3" over
      # only 2 visible cards. A full replace of both lists keeps the cards and
      # the count in agreement, and fixes within-list reordering (also
      # previously invisible) via the single deduped replace.
      #
      # The actor still just gets head :ok — their own DOM is already correct
      # from SortableJS's optimistic move, and they receive these same
      # broadcasts anyway as a subscriber to the board's stream.
      broadcast_list_replace_for(old_list, @card.list)

      head :ok
    else
      head :unprocessable_entity
    end
  end

  # "Copy card" (card modal ⋯ menu). Target list is resolved through the
  # same board-scoped lookup #move uses, so a tampered list_id can't copy a
  # card onto a board the user can't access. The actual duplication lives
  # in Card#copy_to so it's unit-testable on its own.
  def copy
    target_list = board_scoped_list(params[:list_id])
    return head :unprocessable_entity unless target_list

    begin
      new_card = @card.copy_to(list: target_list, title: params[:title], user: current_user, keep: copy_keep_params)
    rescue ActiveRecord::RecordInvalid => e
      # copy_to's transaction already rolled back — nothing was persisted.
      # Same shape as #create's validation-failure redirect: back to a
      # real page with a flash, not a raw 500.
      return redirect_to @card, alert: "Couldn't copy this card: #{e.record.errors.full_messages.to_sentence}"
    end

    # A copy is a new card appearing on the board — same "created" event as
    # #create, from the board watchers' point of view. Deliberately UNLIKE list
    # copy and board copy: those call Card#copy_to per card at the MODEL level
    # (List#copy_to, Board#copy_to), which this controller-level trigger never
    # reaches, so a 20-card list copy stays silent by construction rather than
    # needing its own guard here.
    notify_card_created(new_card, target_list)

    # Land on the copy, board still visible behind it (same as opening any
    # other card) — not a full-page redirect_to card_path, which leaves the
    # board's canvas replaced by an empty page. The new card's insertion
    # into its target list is broadcast (see broadcast_card_insert), not
    # rendered here — the copier is subscribed to that same board stream,
    # so rendering it in this response too would insert it twice. Only the
    # modal replace belongs in this response: it's actor-only (only the
    # copier should be looking at the new card's own modal).
    # Trello lets the copy land at a chosen position. Bottom is just the
    # usual append; anywhere else shifts the cards below, so the whole list
    # is re-broadcast (same as the gap inserter's mid-list create).
    if params[:position].present? && params[:position].to_i < target_list.active_cards.count
      new_card.insert_at(target_list.position_for(new_card, params[:position]))
      broadcast_list_replace(target_list)
    else
      broadcast_card_insert(new_card)
      broadcast_list_card_count(target_list)
    end

    @card = new_card
    reload_card_for_modal!
    resolve_return_to!

    respond_to do |format|
      format.turbo_stream do
        # A keyboard paste (Ctrl/Cmd+V over a list) shouldn't open the copy;
        # its tile arrives by the broadcast above.
        # An empty stream (not a bare head) so a form submission (Create from
        # template) is answered with a stream Turbo can apply.
        next render(turbo_stream: "") if params[:quiet].present?

        render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
      end
      format.html { redirect_to card_path(@card) }
    end
  end

  def edit_description
  end

  def update_description
    if @card.update(description: params[:card][:description])
      @card.log_activity(current_user, "edited_description")
      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream.replace(helpers.dom_id(@card, :description), partial: "cards/description", locals: { card: @card }) }
        format.html { redirect_to @card }
      end
    else
      # cards/edit_description exists only as HTML, so a bare `render
      # :edit_description` raised MissingTemplate for a turbo-stream-only
      # Accept. Reaching this branch at all takes a card whose PERSISTED row is
      # already invalid — description has no validation of its own, so the only
      # way to fail is a pre-existing start_date > due_date (update_column, a
      # data import, an older row). Rare, but a 500 either way.
      error = @card.errors.full_messages.to_sentence

      respond_to do |format|
        format.html { render :edit_description, formats: [:html], status: :unprocessable_entity }

        # Mirrors the success path above — same frame, same partial — plus the
        # error. 200 rather than 422 for the same reason as
        # CardsController#update's rejected branch: this form is frame-targeted
        # (cards/edit_description wraps itself in the card's description frame),
        # and Turbo drops a 4xx turbo-stream response for a frame-targeted
        # submission. Reverting to the read-only description is right here: the
        # thing that needs fixing is the card's dates, not the text just typed.
        format.turbo_stream do
          flash.now[:alert] = error
          @card.reload

          render turbo_stream: [
            turbo_stream.replace(
              helpers.dom_id(@card, :description),
              partial: "cards/description",
              locals: { card: @card }
            ),
            turbo_stream.replace("flash", partial: "shared/flash")
          ]
        end
      end
    end
  end

  # Inline title edit, entered from two places: the board tile's pencil and the
  # card modal's heading. Both can be on the page at the same time (the modal
  # opens OVER the board), so they cannot share a frame id — see #title_context.
  def edit_title
    @title_context = title_context
  end

  # Mirrors #update_description, with one deliberate difference: the title
  # renders on the board TILE, not just inside the modal, so a rename has to
  # reach every viewer of the board. That's the broadcast below.
  #
  # Blur saves; Escape discards without a request (autosubmit#revert), the same
  # as every other inline rename.
  def update_title
    context = title_context

    if @card.update(title: params[:card][:title])
      # Only on a real change: blur-saving means "open the editor, click away"
      # submits an identical title constantly, and each of those would otherwise
      # write a "renamed this card to ..." row. Same condition #update uses.
      @card.log_activity(current_user, "renamed", @card.title) if @card.saved_change_to_title?

      # UNCONDITIONAL, unlike the activity above: in the tile context this
      # broadcast is the only thing that brings the title back out of edit mode
      # for the actor (see the `head :ok` below), so a no-op save still has to
      # push a fresh tile or the input would stay on screen.
      broadcast_card_update

      respond_to do |format|
        format.turbo_stream do
          if params[:quick].present?
            # From Trello's quick card editor (cards/quick_edit): the tile is
            # refreshed by the broadcast above; this just closes the editor.
            render turbo_stream: turbo_stream.update("quick_edit")
          elsif context == "modal"
            # A different target from the broadcast above (the modal's own
            # title frame vs. the board tile), so the two don't collide: the
            # actor gets their heading back in display mode here, and their
            # copy of the board BEHIND the modal is refreshed by the broadcast.
            render turbo_stream: turbo_stream.replace(
              helpers.dom_id(@card, :modal_title),
              partial: "cards/modal_title",
              locals: { card: @card }
            )
          else
            # Tile context: the broadcast above replaces the WHOLE tile, and the
            # actor is subscribed to that same board stream — so the title comes
            # back in display mode for them too. Swapping the tile-title frame
            # back here as well would replace it twice for the actor. Same
            # anti-double-render reasoning as #toggle_complete's board-tile
            # branch, which renders nothing for the same reason.
            head :ok
          end
        end
        format.html { redirect_to @card }
      end
    else
      # Blank title (the only way to fail this action — `validates :title,
      # presence: true`). Same shape as lists#update's failure branch: keep the
      # old title, revert the frame to display mode, surface the error in the
      # flash slot. Not a third invention.
      error = @card.errors.full_messages.to_sentence

      respond_to do |format|
        format.html do
          @title_context = context
          render :edit_title, formats: [:html], status: :unprocessable_entity
        end

        # Deliberately 200, not 422: both forms submit from INSIDE a turbo
        # frame, and Turbo does not apply a turbo-stream response to a
        # frame-targeted submission when the status is 4xx — the body would be
        # correct and the user would see nothing at all. Same 200 + flash.now
        # shape update_description's failure branch already uses.
        format.turbo_stream do
          flash.now[:alert] = error
          # Re-read so the frame renders the card as it actually stands: the
          # rejected value is discarded, never left half-applied on screen.
          @card.reload

          frame, partial =
            if context == "modal"
              [helpers.dom_id(@card, :modal_title), "cards/modal_title"]
            else
              [helpers.dom_id(@card, :tile_title), "cards/tile_title"]
            end

          render turbo_stream: [
            turbo_stream.replace(frame, partial: partial, locals: { card: @card }),
            # Neither title frame contains the flash slot, so without this the
            # alert would never be seen. Same second stream lists#update sends.
            turbo_stream.replace("flash", partial: "shared/flash")
          ]
        end
      end
    end
  end

  def archive
    @card.archive!
    @card.log_activity(current_user, "archived")

    # HERE, not in a model callback or in Card#archive!, and that placement is
    # load-bearing: ListsController#archive_all_cards archives every card in a list
    # by calling card.archive! directly, so a model-level trigger would fire N
    # notifications per subscriber for one bulk click. Living in this controller
    # action means the bulk path can't reach it by construction — pinned by a test
    # in ListsControllerTest.
    #
    # Unarchive deliberately does NOT notify. Trello bundles archive/unarchive
    # under one "Cards archived" toggle, but two actions sharing one preference
    # entry would break the 1:1 action↔preference mapping #notifies? depends on
    # (and which NotificationCoverageTest enforces). One action, archive only.
    @card.subscribers.each do |subscriber|
      Notification.deliver(recipient: subscriber, actor: current_user, notifiable: @card, action: "archived")
    end

    broadcast_card_remove
    broadcast_list_card_count(@card.list)

    respond_to do |format|
      # From inside the card (Trello): stay on it, now showing the archived
      # banner. The board tile still goes away by the broadcast above.
      if params[:from_modal].present?
        format.turbo_stream do
          reload_card_for_modal!
          render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
        end
      end
      format.html { redirect_to board_path(@card.list.board) }
    end
  end

  def toggle_complete
    @card.update!(completed: !@card.completed?)
    @card.log_activity(current_user, @card.completed? ? "completed_card" : "uncompleted_card")

    # true only when this toggle just landed on completed (never on
    # un-completing) — passed to every render path below so the pop
    # animation is a one-shot tied to this exact transition, not a
    # property of the completed state itself.
    just_completed = @card.completed?

    # Re-broadcast the card to all viewers of the board so the green check
    # appears (or disappears) on every connected client. Other connected
    # clients get the pop too (acceptable — they're seeing the state
    # change land in real time same as the actor). The actor themselves
    # only double-renders here when the toggle came from the board tile
    # itself (see the bare `else` below, which renders nothing else), so
    # this is still exactly one visible pop for the actor in every case.
    Turbo::StreamsChannel.broadcast_replace_to(
      @card.list.board,
      target: @card,
      partial: "cards/card",
      locals: { card: @card, just_completed: just_completed }
    )

    # Same idea, per member's own "My Cards" stream (account/cards.html.erb)
    # rather than the board — a card's members aren't all necessarily
    # looking at its board, but anyone with it assigned sees its row
    # everywhere it's open (another tab, or the row behind an open modal).
    # `sort` can't be known per-recipient here (each viewer's own page load
    # picked its own sort param) — "due" is just the account page's own
    # default, only relevant to that row's NEXT toggle's html fallback.
    @card.members.each do |member|
      Turbo::StreamsChannel.broadcast_replace_to(
        member, :cards,
        target: helpers.dom_id(@card, :account_row),
        partial: "account/card_row",
        locals: { card: @card, sort: "due", just_completed: just_completed }
      )
    end

    respond_to do |format|
      format.turbo_stream do
        if params[:from_modal].present?
          # The board-tile toggle relies on the broadcast above (every
          # connected client, including this one, is subscribed via
          # turbo_stream_from @board) — nothing else to render. But this
          # same endpoint is also the modal's title-circle toggle, which
          # isn't on the board page at all; for that one, explicitly
          # refresh the modal frame so the completed state flips in
          # place instead of the request falling through to the html
          # redirect below (which would just empty the modal, since the
          # board page's turbo-frame "modal" placeholder is empty).
          reload_card_for_modal!
          resolve_return_to!
          render turbo_stream: turbo_stream.replace("modal", template: "cards/show", locals: { just_completed: just_completed })
        elsif params[:from_account].present?
          # The account Cards page toggle now relies entirely on the
          # per-member broadcast above (the actor is one of @card.members,
          # so their own row gets replaced by it same as everyone else's) —
          # rendering the row again here too would double the pop for the
          # actor (response + their own broadcast landing back on the same
          # target). Nothing left for this response to do.
          head :ok
        else
          head :no_content
        end
      end
      format.html do
        if params[:from_account].present?
          redirect_to account_cards_path(sort: params[:sort])
        else
          redirect_to board_path(@card.list.board)
        end
      end
    end
  end

  # Watch / stop watching this card — receive its notifications without being a
  # member. Same shape as BoardsController#toggle_favorite: find the join row,
  # destroy it if present, create it if not.
  #
  # Authorization is the standard scoped find (set_card → current_user.all_cards),
  # so a card on a board the user can't reach 404s rather than becoming watchable.
  #
  # DELIBERATELY NO BOARD BROADCAST. Watching changes only per-user state; there
  # is nothing here another viewer of the board should see, and cards/_card is
  # broadcast to the board stream, so anything per-user rendered into it would be
  # shown to everyone (the notification-badge / account-row class of bug). The
  # response replaces the actor's own watch control and nothing else.
  def toggle_watch
    watch = current_user.card_watchers.find_by(card: @card)

    if watch
      watch.destroy
    else
      # find_or_create_by, not create!, so a double-submit is a no-op rather than
      # a RecordNotUnique from the unique index. When the other request's row
      # is caught by the uniqueness validation instead, that raises
      # RecordInvalid: it's watched either way.
      begin
        current_user.card_watchers.find_or_create_by!(card: @card)
      rescue ActiveRecord::RecordInvalid
        raise unless current_user.card_watchers.exists?(card: @card)
      end
    end

    respond_to do |format|
      format.turbo_stream do
        # BOTH targets are actor-only, which is the whole point: still no board
        # broadcast, because watch state is per-user and broadcasting it would
        # show one user's eye to every viewer.
        #
        # The partial reads the state itself (card.watched_by?), same as
        # boards/_star_button — one source of truth, so the response and the
        # initial modal render can't disagree.
        render turbo_stream: [
          turbo_stream.replace(
            helpers.dom_id(@card, :watch),
            partial: "cards/watch_button",
            locals: { card: @card }
          ),
          # Refreshes the per-user id set the tile badges read, so the board
          # behind the modal updates immediately. A no-op when the actor isn't
          # looking at a board page — replace on a missing target does nothing.
          turbo_stream.replace(
            "watched_cards",
            partial: "boards/watched_cards",
            locals: { board: @card.list.board }
          ),
          # The card ⋯ menu's Watch item (Trello has it there too).
          turbo_stream.replace(
            helpers.dom_id(@card, :menu_toggles),
            partial: "cards/menu_toggles",
            locals: { card: @card }
          )
        ]
      end
      format.html { redirect_to @card }
    end
  end

  def unarchive
    return refuse_unarchive if @card.list.archived?

    @card.unarchive!
    @card.insert_at(@card.list.position_for(@card, "bottom"))

    @card.log_activity(current_user, "unarchived")

    # Tell the board's stream to reinsert the card at the bottom of its list.
    # Uses the same helper as create/copy: appending to list_X_cards landed the
    # restored card BELOW the "Add a card" trigger and the gap-inserter overlay,
    # both of which live inside that container.
    broadcast_card_insert(@card)
    broadcast_list_card_count(@card.list)

    # From the archived card's own banner or menu: stay on the card.
    if params[:from_modal].present? && request.format.turbo_stream?
      reload_card_for_modal!
      return render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
    end

    # If the request came from the archive page, return there so the
    # user can keep restoring cards. Otherwise back to the board.
    # params[:from_archive]: the Archived items panel, a frame on the board
    # page (so its referer is the board, not /archive).
    if params[:from_archive].present? || request.referer&.include?("/archive")
      redirect_to archive_board_path(@card.list.board)
    else
      redirect_to @card.list.board
    end
  end

  private

  # A card whose list is archived too can't go back by itself: active on a
  # list that isn't on the board, it would be in neither the archive nor the
  # board. The views don't offer it (nor does Trello); a stale page still can.
  def refuse_unarchive
    message = "\"#{@card.list.name}\" is archived too. Send the list back to the board first, then restore this card."

    if params[:from_modal].present? && request.format.turbo_stream?
      flash.now[:alert] = message
      reload_card_for_modal!
      return render turbo_stream: turbo_stream.replace("modal", template: "cards/show")
    end

    redirect_to archive_board_path(@card.list.board), alert: message, status: :see_other
  end

  def set_card
    @card = current_user.all_cards.find(params[:id])
  end

  # Resolves list_id through the user's scope (raises RecordNotFound, which
  # renders 404, for a list the user can't access at all), then confines it
  # to the card's current board. The UI never offers cross-board moves; if
  # that's ever wanted, this is where you'd strip the card's board-scoped
  # label/member associations before allowing it.
  # Active lists only: an archived list takes no cards (a 404, like a list
  # you can't see). Saved into one, a card disappears from the board without
  # being archived itself, so it isn't in Archived cards either.
  def board_scoped_list(list_id)
    target_list = current_user.all_lists.active.find(list_id)
    target_list.board_id == @card.list.board_id ? target_list : nil
  end

  # keep[checklists|labels|members] = "0" leaves that part out of a copy.
  # Absent keys mean keep, so a copy request without the checkboxes keeps all.
  def copy_keep_params
    keep = params.fetch(:keep, {})
    %i[checklists labels members].index_with { |key| keep[key] != "0" }
  end

  # Finds "@Name" (an active board member) and "#Label" (a label's name, or
  # its colour if unnamed) in a new card's title, case-insensitively and only
  # as whole tokens, so "bob@example.com" or an unknown "#tag" stay as text.
  # Returns [title without them, members, labels]; a title that was nothing
  # but tokens keeps its text rather than going blank.
  def extract_title_tokens(title, board)
    text = title.to_s
    token = ->(prefix, word) { /(?:\A|\s)#{Regexp.escape(prefix)}#{Regexp.escape(word)}(?=\s|\z)/i }

    stripped = text.dup
    # Longest names first, each match removed before the next is tried: when
    # one name starts another ("Al" / "Al Smith"), "@Al Smith" must not also
    # count as "@Al" (it is followed by a space).
    take = lambda do |candidates, prefix, &name_of|
      candidates.select { |c| name_of.call(c).present? }
                .sort_by { |c| -name_of.call(c).length }
                .select { |c| stripped.gsub!(token.call(prefix, name_of.call(c)), " ") }
    end
    members = take.call(board.active_members.to_a, "@", &:name)
    labels = take.call(board.labels.to_a, "#") { |label| label.name.presence || label.color }
    stripped = stripped.squish

    [stripped.presence || text, members, labels]
  end

  def move_params
    params.require(:card).permit(:list_id, :position)
  end

  # Which inline-title frame this request is aiming at. A strict two-value
  # whitelist, never reflected anywhere: the board tile and the card modal can
  # both be showing the same card at once (the modal opens over the board), so
  # they render into SEPARATE frames — dom_id(card, :tile_title) and
  # dom_id(card, :modal_title) — and every render path has to know which. The
  # two response shapes differ too (see #update_title). Anything unrecognised
  # falls back to the tile.
  def title_context
    params[:context] == "modal" ? "modal" : "tile"
  end

  # The gap inserter's position for a new card: the raw position of the card
  # that ends up below it (its tile's data-position), so archived cards are
  # already counted. Places counted on screen (drags, shortcuts, the Move and
  # Copy popovers) go through List#position_for instead.
  def gap_position(position_param, list)
    position_param.to_i.clamp(1, list.cards.count)
  end

  # Re-eager-loads the card and rebuilds @feed so cards/show.html.erb has
  # everything it needs when re-rendered from update (success or failure).
  def reload_card_for_modal!
    @card = current_user.all_cards
                        .includes(
                          :labels,
                          { members: { avatar_attachment: :blob } },
                          { list: { board: [:labels, { members: { avatar_attachment: :blob } }, { user: { avatar_attachment: :blob } }] } },
                          { checklists: :checklist_items },
                          { comments: [{ user: { avatar_attachment: :blob } }, { reactions: :user }] },
                          { activities: { user: { avatar_attachment: :blob } } }
                        )
                        .find(@card.id)
    @feed = (@card.comments + @card.activities).sort_by(&:created_at).reverse
  end

  # Where the modal's close (✕) button and overlay-click should land —
  # normally the card's board, but the account Cards page opens the modal
  # over itself and needs its own close destination back. `return_to` is
  # a strict enum check (never a path/URL), and `sort` is whitelisted to
  # the two values the account page's own sort links produce — neither
  # value is ever reflected into a link/redirect verbatim, so this can't
  # become an open redirect no matter what a client sends.
  def resolve_return_to!
    @return_to_account = params[:return_to] == "account"
    @return_to_sort = %w[due board].include?(params[:sort]) ? params[:sort] : "due"
  end

  # The add-card boxes send a one-off key with each card (create_key.js). A card
  # can be saved although its answer never arrives, and the box then sends it
  # again.
  def create_key
    params[:create_key].to_s.first(64).presence
  end

  # Wherever it is by now: it may have been moved or archived since.
  def card_already_created
    current_user.all_cards.find_by(create_key: create_key) if create_key
  end

  # Broadcast in case the first try broke off before that, and rendered too
  # because whoever sent it again may not be getting broadcasts yet. Neither can
  # show the card twice.
  def answer_repeated_create
    lists = [@list]
    lists << @card.list if @card.list != @list && @card.list.board_id == @list.board_id && !@card.list.archived_at?
    broadcast_repeated_create
    @lists_to_show = lists.map { |list| list_with_cards_preloaded(list) }

    respond_to do |format|
      format.turbo_stream do
        # The box between two cards closes itself (see #create).
        next render(:create) unless card_params[:position].present?

        render turbo_stream: @lists_to_show.map { |list| turbo_stream.replace(list, partial: "lists/list", locals: { list: list }) }
      end
      format.html { redirect_to @list.board }
    end
  end

  # As #create does, so a card at the bottom doesn't close the "Add a card" box
  # someone else is typing in. Not if the card has been moved or archived since:
  # that has been broadcast, and this would put it back.
  def broadcast_repeated_create
    return if @card.list_id != @list.id || @card.archived_at?

    if card_params[:position].present?
      broadcast_list_replace(@list)
    elsif @list.cards.active.maximum(:position) == @card.position
      broadcast_card_insert(@card)
      broadcast_list_card_count(@list)
    end
  end

  def card_params
    params.require(:card).permit(
      :title, :description, :due_date, :start_date, :due_reminder_minutes, :completed, :list_id, :position,
      :latitude, :longitude, :location_name, :location_address,
      attachments: []
    )
  end

  # True when the incoming PATCH is location-only AND every location
  # field is blank AND the card has no existing location. Catches the
  # case from the 12:59:20 logs where an empty location form somehow
  # submitted on a card that never had a location to begin with.
  def location_only_blank_patch?
    p = params[:card] || {}
    location_keys = %w[latitude longitude location_name location_address]
    only_location_keys = (p.keys - location_keys).empty?
    all_blank          = location_keys.all? { |k| p[k].blank? }
    only_location_keys && all_blank && ! @card.location?
  end

  # "Cards moved" notification, shared by BOTH move paths: #move (drag) and
  # #update (the modal's "Move to list"). One helper so the two can't drift.
  #
  # THE GUARD LIVES HERE, not at the call sites. #move also handles reordering
  # WITHIN a list — same endpoint, same params shape — so without this every
  # drag-to-reorder would notify every subscriber of the card. Keeping the check
  # inside the helper means a future third caller inherits it instead of having to
  # remember it. Compares against the pre-update list rather than
  # saved_change_to_list_id? because #update can save the card again (via
  # CardAttachmentService) before this point, which would clear saved_changes.
  #
  # Subscribers wholesale — members ∪ watchers. `deliver` already skips the actor
  # and applies each recipient's preference, same as DueSoonScanJob.
  def notify_card_moved(old_list)
    return if @card.list_id == old_list.id

    @card.subscribers.each do |subscriber|
      Notification.deliver(recipient: subscriber, actor: current_user, notifiable: @card, action: "moved")
    end
  end

  def broadcast_card_remove
    Turbo::StreamsChannel.broadcast_remove_to(@card.list.board, target: @card)
  end

  # Mirror of broadcast_card_remove. Insertion is broadcast (not rendered into
  # the actor's response) so every viewer of the board — including the actor,
  # who is subscribed to the same stream — gets exactly one copy. See
  # #toggle_complete for the same actor-double-render reasoning.
  #
  # Targets "list_#{id}_new_card" (the "Add a card" trigger frame), not the
  # list_#{id}_cards container itself: the trigger lives INSIDE that
  # container (see lists/_list.html.erb), so appending to the container
  # would land the new card after the trigger (and after the gap-inserter
  # overlay), not before it. `before` is what create.turbo_stream.erb
  # already used for the actor-only render this replaces.
  def broadcast_card_insert(card)
    Turbo::StreamsChannel.broadcast_before_to(
      card.list.board,
      target: "list_#{card.list_id}_new_card",
      partial: "cards/card",
      locals: { card: card }
    )
  end

  # Card-count pill only — NOT the whole list header, which owns the rename
  # control, the delete button, and the ... dropdown's Stimulus state (replacing
  # it would tear those down and could slam an open menu shut mid-interaction).
  #
  # Called from every path that changes a list's active-card count, EXCEPT the
  # ones that already broadcast a full list replace (ListsController#sort,
  # #archive_all_cards, and #create's gap-insert branch) — those re-render the
  # pill as part of the list partial, so adding this would double up.
  #
  # The list is reloaded so active_cards.size reflects the change that just
  # happened rather than an association cached before it.
  def broadcast_list_card_count(list)
    list = list.reload

    Turbo::StreamsChannel.broadcast_replace_to(
      list.board,
      target: "list_#{list.id}_card_count",
      partial: "lists/card_count",
      locals: { list: list }
    )
  end

  # Full replace of a list column for everyone viewing its board.
  #
  # This is what makes moves live. Deliberately NOT broadcast_card_remove +
  # broadcast_card_insert: the insert targets `before` the "Add a card" trigger,
  # so it always lands at the BOTTOM, while a drag can drop a card anywhere
  # mid-list. lists/_list renders active_cards in position order, so a full
  # replace gets arbitrary drop positions right for free — and re-renders the
  # header, which carries list_X_card_count, so the count pill comes along.
  #
  # Keyed off `list.board` rather than one assumed board so each list is
  # published to its own board's stream. (Today source and destination always
  # share a board — board_scoped_list confines the target to
  # @card.list.board_id — so this is equivalent, not load-bearing. It stays
  # per-list so it can't silently become wrong if that guard ever loosens.)
  #
  # The includes are mandatory: rendering a whole list means rendering every
  # cards/_card in it, which without the preload is an N+1 across the list.
  # Same preload ListsController#broadcast_list_replace uses.
  def broadcast_list_replace(list)
    Turbo::StreamsChannel.broadcast_replace_to(
      list.board,
      target: helpers.dom_id(list),
      partial: "lists/list",
      locals: { list: list_with_cards_preloaded(list) }
    )
  end

  def list_with_cards_preloaded(list)
    current_user.all_lists
                .includes(active_cards: Card::BOARD_PAGE_INCLUDES)
                .find(list.id)
  end

  # A move touches two lists — or one, when the card never left its list.
  # Dedupes so a same-list reorder broadcasts a single replace.
  def broadcast_list_replace_for(*lists)
    lists.compact.uniq(&:id).each { |list| broadcast_list_replace(list) }
  end
end
