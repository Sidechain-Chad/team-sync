# Trello's comment reactions: POST toggles the viewer's reaction with one
# emoji. The comment's reactions re-render in place for the actor and, by
# broadcast, for everyone else viewing the card. Only the reactions, never the
# whole comment: its author may have the edit form open in it.
class CommentReactionsController < ApplicationController
  before_action :authenticate_user!

  def create
    comment = Comment.where(card_id: current_user.all_cards.select(:id)).find(params[:comment_id])
    emoji = params[:emoji].to_s
    return head :unprocessable_entity unless CommentReaction::EMOJI.include?(emoji)

    existing = comment.reactions.find_by(user: current_user, emoji: emoji)
    if existing
      existing.destroy!
    else
      begin
        comment.reactions.create!(user: current_user, emoji: emoji)
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
        # A double-click's other request added it first (it was looked up
        # before that insert): the reaction is there, which is what this
        # click asked for, so answer with the comment as it stands.
        raise unless comment.reactions.exists?(user: current_user, emoji: emoji)
      end
    end

    comment = Comment.includes(reactions: :user).find(comment.id)
    target = helpers.dom_id(comment, :reactions)
    comment.broadcast_replace_to comment.card, target: target, partial: "comments/reactions"
    render turbo_stream: turbo_stream.replace(target, partial: "comments/reactions", locals: { comment: comment })
  end
end
