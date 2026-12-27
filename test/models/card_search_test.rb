require "test_helper"

# Trello's search operators (trello.com search, and Trello's "Searching for
# cards" help), for the features TeamSync has.
class CardSearchTest < ActiveSupport::TestCase
  setup do
    @me = User.create!(email: "searcher@example.com", password: "password", name: "Sam Searcher")
    @ada = User.create!(email: "ada.search@example.com", password: "password", name: "Ada Lovelace")
    @roadmap = @me.boards.create!(name: "Roadmap")
    @ops = @me.boards.create!(name: "Operations")
    @todo = @roadmap.lists.create!(name: "To Do", position: 1)
    @doing = @roadmap.lists.create!(name: "Doing", position: 2)
    @ops_list = @ops.lists.create!(name: "Backlog", position: 1)
    @red = @roadmap.labels.create!(color: "red", name: "Urgent")
  end

  def card(title, list: @todo, **attrs)
    list.cards.create!(title: title, position: list.cards.count + 1, **attrs)
  end

  def titles(query, user: @me)
    CardSearch.new(user, query).cards.map(&:title)
  end

  test "plain words match card names, every word, any case, word starts included" do
    card("Fix the login page")
    card("Login audit")
    card("Unrelated", description: "login mentioned only in the description")

    assert_equal ["Fix the login page", "Login audit"].sort, titles("LOG").sort
    assert_equal ["Fix the login page"], titles("login fix")
  end

  test "words match the start of a word in the name, not the middle, like Trello" do
    card("Checkout flow")
    card("Event schema")
    card("Re-check totals")

    assert_equal ["Checkout flow", "Re-check totals"].sort, titles("che").sort
    assert_equal [], titles("kout")
  end

  test "description: and comment: search those fields, name: the name" do
    a = card("Alpha", description: "talks about kerberos")
    b = card("Beta")
    b.comments.create!(user: @me, content: "kerberos came up here")
    card("Kerberos card")

    assert_equal ["Alpha"], titles("description:kerberos")
    assert_equal ["Beta"], titles("comment:kerberos")
    assert_equal ["Kerberos card"], titles("name:kerberos")
    assert a && b
  end

  test "board: and list: narrow by where the card lives, quoted names included" do
    card("Roadmap card")
    card("Doing card", list: @doing)
    card("Ops card", list: @ops_list)

    assert_equal ["Ops card"], titles("board:operations")
    assert_equal ["Doing card"], titles("list:doing")
    assert_equal ["Roadmap card"], titles('list:"to do"')
  end

  test "@me and @name find cards by member, #label by label name or colour" do
    mine = card("Mine")
    hers = card("Hers")
    labelled = card("Labelled")
    mine.members << @me
    hers.members << @ada
    labelled.labels << @red

    assert_equal ["Mine"], titles("@me")
    assert_equal ["Hers"], titles("@ada")
    assert_equal ["Labelled"], titles("#urgent")
    assert_equal ["Labelled"], titles("#red")
  end

  test "is: complete, incomplete, starred, archived" do
    card("Done", completed: true)
    card("Open")
    card("Shelved", archived_at: 1.day.ago)
    card("Ops", list: @ops_list)
    @me.board_favorites.create!(board: @ops)

    assert_equal ["Done"], titles("is:complete")
    assert_equal %w[Open Ops].sort, titles("is:incomplete").sort
    assert_equal ["Ops"], titles("is:starred")
    assert_equal ["Shelved"], titles("is:archived")
    assert_not_includes titles(""), "Shelved", "archived cards stay out unless asked for"
  end

  test "has: description, members, cover, attachments" do
    card("Described", description: "words")
    membered = card("Membered")
    membered.members << @me
    card("Covered", cover_color: "green")
    card("Plain")
    linked = card("Linked")
    linked.links.create!(url: "https://example.com")

    assert_equal ["Described"], titles("has:description")
    assert_equal ["Membered"], titles("has:members")
    assert_equal ["Covered"], titles("has:cover")
    assert_equal ["Linked"], titles("has:attachments")
  end

  test "due: ranges, overdue and completion" do
    card("Tomorrow", due_date: 20.hours.from_now)
    card("Next week", due_date: 5.days.from_now)
    card("Late", due_date: 2.days.ago)
    card("Late but done", due_date: 2.days.ago, completed: true)
    card("Undated")

    assert_equal ["Tomorrow"], titles("due:day")
    assert_equal ["Next week", "Tomorrow"].sort, titles("due:week").sort
    assert_equal ["Late"], titles("due:overdue")
    assert_equal ["Late but done"], titles("due:complete")
    assert_equal ["Late", "Next week", "Tomorrow"].sort, titles("due:incomplete").sort
  end

  test "edited: and created: take day, week, month, year or a number of days" do
    old = card("Old")
    old.update_columns(updated_at: 10.days.ago, created_at: 40.days.ago)
    card("Fresh")

    assert_equal ["Fresh"], titles("edited:day")
    assert_equal ["Fresh"], titles("edited:week")
    assert_equal %w[Fresh Old].sort, titles("edited:30").sort
    assert_equal ["Fresh"], titles("created:month")
  end

  # A huge day count used to put the timestamp outside PostgreSQL's range
  # ("timestamp out of range", a 500). It's capped at 100 years instead.
  test "a huge number of days in created:, edited: or due: still searches" do
    card("Fresh", due_date: 3.days.from_now)

    assert_equal ["Fresh"], titles("created:999999999")
    assert_equal ["Fresh"], titles("edited:99999999999999999999")
    assert_equal ["Fresh"], titles("due:999999999")
  end

  test "sort: edited, created and due order the results" do
    a = card("A", due_date: 3.days.from_now)
    b = card("B", due_date: 1.day.from_now)
    a.update_columns(updated_at: 1.hour.ago, created_at: 2.days.ago)
    b.update_columns(updated_at: 2.hours.ago, created_at: 1.day.ago)

    assert_equal %w[A B], titles("sort:edited")
    assert_equal %w[B A], titles("sort:created")
    assert_equal %w[B A], titles("sort:due")
  end

  test "an unknown operator is just a word to search for" do
    card("ratio 16:9 screens")
    assert_equal ["ratio 16:9 screens"], titles("16:9")
  end

  test "only cards on the user's open boards are ever found" do
    card("Visible thing")
    closed = @me.boards.create!(name: "Closed one")
    closed.lists.create!(name: "L", position: 1).cards.create!(title: "Closed thing", position: 1)
    closed.close!
    stranger = User.create!(email: "stranger.search@example.com", password: "password", name: "Stranger")
    stranger.boards.create!(name: "Theirs").lists.create!(name: "L", position: 1).cards.create!(title: "Their thing", position: 1)

    assert_equal ["Visible thing"], titles("thing")
    assert_equal [], titles("thing", user: stranger) - ["Their thing"]
  end

  test "operators? says whether the query filters beyond plain words, and text is what's left" do
    assert_not CardSearch.new(@me, "login page").operators?
    search = CardSearch.new(@me, 'login board:"Road map" is:starred')
    assert search.operators?
    assert_equal "login", search.text
  end

  test "words that start with punctuation or a symbol are found" do
    card("R & D budget")
    card("[WIP] login")
    card("Plan - phase 2")
    card("Trip $500")
    card("Unrelated")

    assert_equal ["R & D budget"], titles("R & D budget")
    assert_equal ["[WIP] login"], titles("[WIP]")
    assert_equal ["Plan - phase 2"], titles("Plan - phase 2")
    assert_equal ["Trip $500"], titles("$500")
  end

  test "@ and # take a quoted name with a space" do
    hers = card("Hers")
    hers.members << @ada
    label = @roadmap.labels.create!(color: "blue", name: "High Priority")
    labelled = card("Labelled")
    labelled.labels << label

    assert_equal ["Hers"], titles('@"Ada Lovelace"')
    assert_equal ["Labelled"], titles('#"High Priority"')
  end

  # The search page's board chips each add a board:, to include that board too.
  test "several board: filters find cards on any of those boards" do
    card("Roadmap login")
    card("Ops login", list: @ops_list)
    other = @me.boards.create!(name: "Elsewhere").lists.create!(name: "L")
    card("Other login", list: other)

    assert_equal ["Ops login", "Roadmap login"], titles('login board:"Roadmap" board:"Operations"').sort
    assert_equal ["Roadmap login"], titles('board:"Roadmap" board:"Operations" list:"to do"')
  end
end
