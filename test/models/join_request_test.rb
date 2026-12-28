require "test_helper"

# Asking to join a board while something else is happening to the account.
class JoinRequestTest < ActiveSupport::TestCase
  self.lock_threads = false # each thread gets its own connection, as separate requests do

  setup    { @kit = elsewhere { User.create!(email: "kit-#{SecureRandom.hex(4)}@example.com", password: "password", name: "Kit") }.value }
  teardown do
    # Saved for real, so cleared up by hand.
    elsewhere do
      [JoinRequest.where(user: @kit), Notification.where(actor: @kit), User.where(id: @kit)].each(&:delete_all)
    end.join
  end

  # Neither can see what the other is about to save, whichever is first.
  test "asking just before the account's closing is saved leaves nothing for the admins" do
    assert_nothing_left(first: :ask, just_before_saving: :close)
  end

  test "closing the account just before the request is saved leaves nothing for the admins" do
    assert_nothing_left(first: :close, just_before_saving: :ask)
  end

  # Saving a notification for someone holds their row a little (its foreign key),
  # while it already holds their place on the board. Closing their account wants
  # that place too, so if it held out for the row, each could wait for the other.
  test "closing an account doesn't wait for a notification that's being saved for them" do
    on_other_connection do |conn|
      conn.transaction do
        conn.execute("SELECT 1 FROM users WHERE id = #{@kit.id} FOR KEY SHARE")
        elsewhere do
          User.transaction do
            User.connection.execute("SET LOCAL lock_timeout = '300ms'")
            close
          end
        end.join
      end
    end
    assert User.find(@kit.id).deactivated?
  end

  private

  def elsewhere(&block) = Thread.new { ActiveRecord::Base.connection_pool.with_connection(&block) }

  def ask   = AskToJoinJob.perform_now(User.find(@kit.id), Board.first.id)
  def close = User.find(@kit.id).deactivate!

  def assert_nothing_left(first:, just_before_saving:)
    other = nil
    watch = Object.new
    watch.define_singleton_method(:finish) { |*| }
    watch.define_singleton_method(:start) do |_name, _id, payload|
      other.call if Thread.current[:saving] && payload[:sql] == "COMMIT"
    end
    done = false
    other = lambda do
      next if done

      done = true
      elsewhere { send(first) }.join(5) or flunk "it waited"
    end

    ActiveSupport::Notifications.subscribed(watch, "sql.active_record") do
      elsewhere { Thread.current[:saving] = true; send(just_before_saving) }.join
    end

    assert done
    assert User.find(@kit.id).deactivated?
    assert_not JoinRequest.exists?(user: @kit)
    assert_not Notification.exists?(actor: @kit)
  end
end
