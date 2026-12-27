require "test_helper"

# The log the hourly invite limit counts (Board#share_with).
class BoardInviteSendTest < ActiveSupport::TestCase
  setup { @user = users(:one) }

  test "the limit counts only the last hour's sends" do
    (BoardInviteSend::HOURLY_LIMIT - 1).times { BoardInviteSend.record(@user) }
    assert_not BoardInviteSend.limit_reached?(@user)

    BoardInviteSend.record(@user)
    assert BoardInviteSend.limit_reached?(@user)
    assert_not BoardInviteSend.limit_reached?(users(:two))

    travel 61.minutes
    assert_not BoardInviteSend.limit_reached?(@user)
  end

  test "recording a send clears that person's sends from before the hour" do
    BoardInviteSend.record(@user)
    BoardInviteSend.record(users(:two))
    travel 61.minutes

    BoardInviteSend.record(@user)

    assert_equal 1, BoardInviteSend.where(sender: @user).count
    assert_equal 1, BoardInviteSend.where(sender: users(:two)).count
  end

  test "deleting someone deletes their sends" do
    BoardInviteSend.record(@user)
    @user.destroy!

    assert_not BoardInviteSend.exists?(sender_id: @user.id)
  end
end
