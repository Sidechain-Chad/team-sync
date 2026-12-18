ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...

    # What the browser sends when a card link loads into the modal frame.
    # Without it, CardsController#show answers with the card's whole BOARD page
    # (a card URL opened directly), not the modal markup.
    MODAL_FRAME = { "Turbo-Frame" => "modal" }.freeze

    # Counts SQL queries executed inside the block, excluding schema/
    # transaction chatter.
    def count_queries(&block)
      count = 0
      counter = ->(*, payload) {
        next if payload[:name].in?(["SCHEMA", "TRANSACTION"])
        next if payload[:sql].start_with?("BEGIN", "COMMIT")
        count += 1
      }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
      count
    end

    # Fails if the block runs more than `n` queries. Use this to pin an N+1
    # fix in place — the real detector is asserting the count stays FLAT as
    # the dataset grows, not just that it's "low" for one size (see
    # BoardsControllerTest's "query count stays flat" test).
    def assert_max_queries(n, &block)
      count = count_queries(&block)
      assert count <= n, "Expected at most #{n} queries, got #{count}"
    end

    # [[action, target], ...] for a captured broadcast list, one pair per
    # broadcast. Asserting on targets (rather than just counting) is what lets a
    # test distinguish a legitimate extra broadcast from a duplicated one.
    def broadcast_targets(broadcasts)
      broadcasts.map do |payload|
        payload.match(/<turbo-stream action="([^"]+)" target="([^"]+)"/).captures
      end
    end

    # The single captured broadcast aimed at `target`, or nil.
    def broadcast_for(broadcasts, target)
      broadcasts.find { |payload| payload.include?(%(target="#{target}")) }
    end
  end
end
