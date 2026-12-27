require "test_helper"

# Notifications go only to people who can still open the board. Removing a
# member clears their notifications about it (BoardUser#drop_ties_to_board),
# but one already on its way (a comment posted at that moment, read the
# card's subscribers before the removal) used to land just after the
# clear-out, quoting a card on a board they'd been removed from.
class NotificationAccessTest < ActiveSupport::TestCase
  # The race test below needs a connection per thread: by default tests
  # share one, which runs the threads one after the other anyway.
  self.lock_threads = false

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test # the badge broadcast, see NotificationTest
    @card = cards(:one) # on board one, owned by users(:one)
    @outsider = users(:two)
  end

  teardown { ActiveJob::Base.queue_adapter = @old_adapter }

  test "someone who isn't on the board isn't notified about it" do
    comment = @card.comments.create!(user: users(:one), content: "Hi")

    [@card, comment, boards(:one)].each do |notifiable|
      assert_nil Notification.deliver(recipient: @outsider, actor: users(:one), notifiable: notifiable, action: "comment")
    end
    assert_empty @outsider.notifications
  end

  test "members and the owner are notified" do
    member = User.create!(email: "member@example.com", password: "password")
    boards(:one).board_users.create!(user: member)

    assert Notification.deliver(recipient: member, actor: users(:one), notifiable: @card, action: "comment")
    assert Notification.deliver(recipient: users(:one), actor: member, notifiable: @card, action: "comment")
  end

  # Thread A delivers and stops just after checking the membership; thread B
  # removes the member meanwhile. B must wait for A's notification, so its
  # clear-out deletes it. (Separate connections, so the membership row is
  # committed and everything is cleaned up by hand.)
  test "a notification racing the member's removal doesn't outlive it" do
    membership_id = on_other_connection do |conn|
      conn.select_value("INSERT INTO board_users (board_id, user_id, created_at, updated_at) " \
                        "VALUES (#{boards(:one).id}, #{@outsider.id}, now(), now()) RETURNING id")
    end

    checked = false
    thread_b = Thread.new do
      Thread.stop # until A has checked
      ActiveRecord::Base.connection_pool.with_connection { BoardUser.find(membership_id).destroy }
    end
    pause_after_check = lambda do |*, payload|
      next unless Thread.current[:race_thread_a] && !checked && payload[:sql] =~ /FROM "board_users"/

      checked = true
      sleep 0.01 until thread_b.stop?
      thread_b.wakeup
      thread_b.join(1) # B removes now; with the lock it waits for A instead
    end

    ActiveSupport::Notifications.subscribed(pause_after_check, "sql.active_record") do
      thread_a = Thread.new do
        Thread.current[:race_thread_a] = true
        ActiveRecord::Base.connection_pool.with_connection do
          Notification.deliver(recipient: @outsider, actor: users(:one), notifiable: Card.find(@card.id), action: "comment")
        end
      end
      thread_a.join
      thread_b.kill unless checked # never woken: don't wait for it forever
      thread_b.join
    end

    assert checked, "thread A never checked the membership"
    assert_not BoardUser.exists?(membership_id)
    assert_empty Notification.where(recipient: @outsider)
  ensure
    on_other_connection do |conn|
      conn.exec_delete("DELETE FROM notifications WHERE recipient_id = #{@outsider.id}", "cleanup")
      conn.exec_delete("DELETE FROM board_users WHERE id = #{membership_id.to_i}", "cleanup") if membership_id
    end
  end
end
