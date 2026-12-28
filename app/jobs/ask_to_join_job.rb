# Carries out Ask to join after the page has been answered: how long it took would
# otherwise say whether there is such a board (JoinRequestsController#create).
class AskToJoinJob < ApplicationJob
  def perform(user, board_id)
    # Unscoped on purpose: they aren't on it.
    Board.find_by(id: board_id)&.ask_to_join(user)
  end
end
