require "test_helper"

# The invite Share sends to an email with no account (Trello's "invited you
# to a board" mail). Rendering it is what proves the link can be built at all:
# mail has no request, so a missing host only shows up here.
class BoardInvitationMailerTest < ActionMailer::TestCase
  setup do
    @inviter = users(:one)
    @inviter.update!(name: "Robin Owner")
    @board = boards(:one)
    @board.update!(name: "Launch Plan")
    @invitation = @board.invitations.create!(email: "newperson@example.com", inviter: @inviter)
    @mail = BoardInvitationMailer.invite(@invitation)
  end

  test "it goes to the invited address, from the app's sender, naming who and which board" do
    assert_equal ["newperson@example.com"], @mail.to
    assert_equal [Rails.application.config.x.mailer_from[/[^<\s]+@[^>\s]+/]], @mail.from
    assert_equal "Robin Owner invited you to Launch Plan on TeamSync", @mail.subject
  end

  test "both parts carry the board, the inviter and the link that joins it" do
    link = Rails.application.routes.url_helpers.accept_invitation_url(
      @invitation.token, **Rails.application.config.action_mailer.default_url_options
    )

    [@mail.html_part, @mail.text_part].each do |part|
      body = part.body.decoded
      assert_includes body, "Robin Owner"
      assert_includes body, "Launch Plan"
      assert_includes body, link
    end
  end
end
