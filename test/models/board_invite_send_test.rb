require "test_helper"

# The log the hourly invite limit counts (Board#share_with): a send is
# reserved before its email goes out and released if it isn't sent.
class BoardInviteSendTest < ActiveSupport::TestCase
  # Each thread gets its own connection (the race test below): by default
  # tests share one, which runs the threads one after the other anyway.
  self.lock_threads = false

  setup { @user = users(:one) }

  test "only the last hour's sends count toward the limit" do
    BoardInviteSend::HOURLY_LIMIT.times { assert BoardInviteSend.reserve(@user) }
    assert_nil BoardInviteSend.reserve(@user)
    assert BoardInviteSend.reserve(users(:two)), "another person's sends are their own"

    travel 61.minutes
    assert BoardInviteSend.reserve(@user)
  end

  test "reserving clears that person's sends from before the hour" do
    BoardInviteSend.reserve(@user)
    BoardInviteSend.reserve(users(:two))
    travel 61.minutes

    BoardInviteSend.reserve(@user)

    assert_equal 1, BoardInviteSend.where(sender: @user).count
    assert_equal 1, BoardInviteSend.where(sender: users(:two)).count
  end

  test "deleting someone deletes their sends" do
    BoardInviteSend.reserve(@user)
    @user.destroy!

    assert_not BoardInviteSend.exists?(sender_id: @user.id)
  end

  # Anything saved with their name on it holds their row a little, until it's all
  # saved. Waiting for that here would tell someone who asks to join a board twice
  # running that there is one (AskToJoinJob).
  test "reserving doesn't wait for something else of theirs being saved" do
    on_other_connection do |conn|
      conn.transaction do
        conn.execute("SELECT 1 FROM users WHERE id = #{@user.id} FOR KEY SHARE")
        ActiveRecord::Base.connection.execute("SET LOCAL lock_timeout = '300ms'")
        assert BoardInviteSend.reserve(@user)
      end
    end
  end

  # The limit was counted before the send was recorded, with nothing in
  # between, so many Shares at once could each count under the limit and all
  # send. Thread A stops just after its count while thread B reserves: B
  # must wait for A, then find the limit reached. (Separate connections, so
  # the rows are committed and cleaned up by hand.)
  test "two reservations at once can't both take the last send" do
    on_other_connection do |conn|
      (BoardInviteSend::HOURLY_LIMIT - 1).times do
        conn.exec_insert("INSERT INTO board_invite_sends (sender_id, created_at) VALUES ($1, now())", "setup", [@user.id])
      end
    end

    results = {}
    started = false
    thread_b = Thread.new do
      Thread.stop # until A has counted
      ActiveRecord::Base.connection_pool.with_connection { results[:b] = BoardInviteSend.reserve(@user) }
    end
    pause_after_count = lambda do |*, payload|
      next unless Thread.current[:race_thread_a] && !started && payload[:sql] =~ /SELECT COUNT.*board_invite_sends/m

      started = true
      sleep 0.01 until thread_b.stop?
      thread_b.wakeup
      thread_b.join(1) # B runs now; with the lock it waits for A instead
    end

    ActiveSupport::Notifications.subscribed(pause_after_count, "sql.active_record") do
      thread_a = Thread.new do
        Thread.current[:race_thread_a] = true
        ActiveRecord::Base.connection_pool.with_connection { results[:a] = BoardInviteSend.reserve(@user) }
      end
      thread_a.join
      thread_b.join
    end

    assert started, "thread A never counted"
    assert_equal 1, results.values.compact.size, "exactly one of the two gets the last send"
  ensure
    on_other_connection do |conn|
      conn.exec_delete("DELETE FROM board_invite_sends WHERE sender_id = $1", "cleanup", [@user.id])
    end
  end
end
