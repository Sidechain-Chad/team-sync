# Trello's comment reactions: POST toggles the viewer's reaction with one
# emoji. The comment re-renders in place for the actor and, by broadcast,
# for everyone else viewing the card.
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

    comment = Comment.includes(user: { avatar_attachment: :blob }, reactions: :user).find(comment.id)
    comment.broadcast_replace_to comment.card, partial: "comments/comment"
    render turbo_stream: turbo_stream.replace(comment, partial: "comments/comment", locals: { comment: comment })
  end
end
