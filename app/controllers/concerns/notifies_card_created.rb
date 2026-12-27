# "Cards created" notification (cards_created), for a single new card however it
# was made: the composer and Copy card (CardsController), Convert to card
# (ChecklistItemsController). List and board copies stay quiet: they copy at
# the model level (Card#copy_to) and never come through here.
#
# Audience is the WATCHERS of the board or of the card's list (Trello's list
# Watch), each once, not `card.subscribers`: a brand-new card has no members or
# watchers of its own yet, and telling every board MEMBER about every new card
# would be exactly the spam Trello avoids. `deliver` already skips the actor.
module NotifiesCardCreated
  extend ActiveSupport::Concern

  private

  def notify_card_created(card, list)
    (list.watchers.to_a | list.board.watchers.to_a).each do |watcher|
      Notification.deliver(recipient: watcher, actor: current_user, notifiable: card, action: "cards_created")
    end
  end
end
