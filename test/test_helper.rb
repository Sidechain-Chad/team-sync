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

    # Recreates a double-click race: runs the block (a request), and right
    # after the request's nth SELECT on `table` inserts `row` through a second,
    # committed connection, as the other click's request would. (Inserted in
    # the request's own transaction, it would roll back with the request's
    # failed insert.) Committed, it outlives the test transaction, so teardown
    # deletes it again (after_teardown). Asserts the race actually happened.
    def race_insert(table, row, after_lookup: 1, &request)
      lookups = 0
      inserted = false
      other_request = lambda do |*, payload|
        next if inserted || payload[:name] == "SCHEMA" || payload[:sql] !~ /\ASELECT .*FROM "#{table}"/m
        lookups += 1
        next unless lookups == after_lookup

        inserted = true
        (@race_rows ||= []) << [table, row]
        on_other_connection do |conn|
          columns = row.keys + %i[created_at updated_at]
          values = row.keys.each_index.map { |i| "$#{i + 1}" } + %w[now() now()]
          conn.exec_insert("INSERT INTO #{table} (#{columns.join(", ")}) VALUES (#{values.join(", ")})", "race", row.values)
        end
      end

      ActiveSupport::Notifications.subscribed(other_request, "sql.active_record", &request)
      assert inserted, "the race was never simulated: no SELECT on #{table}"
    end

    # After super, which rolls the test's transaction back: until then that
    # transaction may hold locks on the raced rows, and the delete would wait
    # on it forever.
    def after_teardown
      super
    ensure
      @race_rows&.each do |table, row|
        on_other_connection do |conn|
          where = row.keys.each_index.map { |i| "#{row.keys[i]} = $#{i + 1}" }.join(" AND ")
          conn.exec_delete("DELETE FROM #{table} WHERE #{where}", "race cleanup", row.values)
        end
      end
    end

    def on_other_connection
      pool = ActiveRecord::Base.connection_pool
      conn = pool.checkout
      yield conn
    ensure
      pool.checkin(conn) if conn
    end

    # Runs `change` as if it came first while the request in the block waited for its
    # turn (Board#take_turn): after the request was allowed in, and just before the lock reads the board.
    def meanwhile(change, &request)
      changed = false
      watch = Object.new
      watch.define_singleton_method(:finish) { |*| }
      watch.define_singleton_method(:start) do |_name, _id, payload|
        next if changed || !payload[:sql].match?(/FROM "boards".*FOR NO KEY UPDATE/m)
        changed = true
        change.call
      end
      ActiveSupport::Notifications.subscribed(watch, "sql.active_record", &request)
      assert changed, "it never took a turn"
    end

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
