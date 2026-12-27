# Trello's card search: plain words plus Trello's search operators, for the
# features TeamSync has. Used by the Advanced search page (/search) and the
# top-nav quick search.
#
#   words            match the start of words in card names (every word, any case)
#   name: description: comment:     search that field instead
#   board:X list:X   where the card lives (part of the name; quote spaces);
#                    several board: filters mean any of those boards
#   @me @name        cards with that member (@"Al Smith" for a space)
#   #label           label name or colour (#"High priority" for a space)
#   is:complete is:incomplete is:starred is:archived is:open
#   has:attachments has:description has:cover has:members
#   due:day|week|month|overdue|complete|incomplete|N   (N = within N days)
#   edited:… created:…   day|week|month|year|N  (in the last …)
#   sort:edited|created|due
#
# An operator TeamSync doesn't know is searched for as a word, as in Trello.
#
# Scope: only cards on the user's open boards (current_user.open_cards), like
# every other card read in the app. Closed boards stay out of search on
# purpose (see SearchController). Archived cards appear only with is:archived.
class CardSearch
  TOKEN = /[@#]"[^"]*"|\S+:"[^"]*"|"[^"]*"|\S+/
  PERIODS = { "day" => 1, "week" => 7, "month" => 30, "year" => 365 }.freeze
  # A day count is capped at 100 years: a huge number would put the timestamp
  # outside PostgreSQL's range ("timestamp out of range", a 500).
  MAX_DAYS = 36_500
  KNOWN = %w[name description comment board list is has due edited created sort].freeze

  # text: the plain words, unquoted. plain_query: the same words as typed,
  # quoted phrases still quoted, so it can be searched for again.
  attr_reader :text, :plain_query

  def initialize(user, query)
    @user = user
    @query = query.to_s
    @words = []
    @filters = []
    @board_names = []
    @typed_words = []
    parse
    @text = @words.join(" ")
    @plain_query = @typed_words.join(" ")
  end

  # True when anything beyond plain words narrows or orders the results. Trello
  # shows only card results then (no Boards section).
  def operators?
    @filters.any?
  end

  def blank?
    @words.empty? && @filters.empty?
  end

  def cards(limit: nil)
    scope = Card.where(list_id: @user.open_lists.select(:id))
    scope = @archived ? scope.archived : scope.active
    # Like Trello, a word matches the START of a word in the name ("che" finds
    # "Checkout" and "Re-check", not "schema"): Postgres's \m is a word start.
    # A word starting with punctuation ("&", "(draft)") can't match after \m,
    # which needs a letter, digit or underscore next, so it goes without.
    @words.each do |word|
      start = word.match?(/\A[[:alnum:]_]/) ? "\\m" : ""
      scope = scope.where("cards.title ~* ?", "#{start}#{Regexp.escape(word)}")
    end
    @filters.each { |filter| scope = filter.call(scope) }
    scope = order(scope)
    scope = scope.limit(limit) if limit
    scope.includes(:labels, list: :board)
  end

  private

  attr_reader :user

  def parse
    @query.scan(TOKEN).each do |token|
      key, value = token.split(":", 2)
      words_before = @words.size
      if value && KNOWN.include?(key.downcase) && value.present?
        apply(key.downcase, unquote(value))
      elsif token.start_with?("@") && token.length > 1
        member(unquote(token[1..]))
      elsif token.start_with?("#") && token.length > 1
        label(unquote(token[1..]))
      else
        @words << unquote(token)
      end
      # name:x is just x, a word in the name; anything else is as typed.
      @typed_words << (key.casecmp?("name") && value.present? ? value : token) if @words.size > words_before
    end
  end

  def apply(key, value)
    case key
    when "name"        then @words << value
    when "description" then filter { |s| s.where("cards.description ILIKE ?", like(value)) }
    when "comment"     then filter { |s| s.where(id: Comment.where("content ILIKE ?", like(value)).select(:card_id)) }
    when "board"       then board(value)
    when "list"        then filter { |s| s.where(list_id: List.where("lists.name ILIKE ?", like(value)).select(:id)) }
    when "is"          then is(value.downcase)
    when "has"         then has(value.downcase)
    when "due"         then due(value.downcase)
    when "edited"      then since(:updated_at, value.downcase)
    when "created"     then since(:created_at, value.downcase)
    when "sort"        then sort(value.downcase)
    end
  end

  # A card is on one board, so a second board: adds that board to the search
  # rather than ruling out everything: one filter, matching any of the names.
  def board(value)
    @board_names << value
    return if @board_names.many?

    filter do |s|
      boards = Board.where("boards.name ILIKE ANY (ARRAY[?])", @board_names.map { |name| like(name) })
      s.where(list_id: List.where(board_id: boards.select(:id)).select(:id))
    end
  end

  # An operator, so it counts for operators?, though it filters nothing.
  def sort(value)
    return @words << "sort:#{value}" unless %w[edited created due].include?(value)

    @sort = value
    filter { |s| s }
  end

  def is(value)
    case value
    when "complete"   then filter { |s| s.where(completed: true) }
    when "incomplete" then filter { |s| s.where(completed: false) }
    when "starred"    then filter { |s| s.where(list_id: List.where(board_id: user.favorited_boards.select(:id)).select(:id)) }
    when "archived"   then (@archived = true) && filter { |s| s }
    when "open"       then filter { |s| s }
    else @words << "is:#{value}"
    end
  end

  def has(value)
    case value
    when "description" then filter { |s| s.where("cards.description IS NOT NULL AND cards.description <> ''") }
    when "members"     then filter { |s| s.where(id: CardMember.select(:card_id)) }
    when "attachments" then filter { |s| s.where("cards.links_count > 0").or(s.where(id: attachment_card_ids)) }
    when "cover"
      # A colour cover, or the first image unless the cover was removed (Card#cover_image).
      filter { |s| s.where.not(cover_color: [nil, ""]).or(s.where(cover_removed: false, id: attachment_card_ids(images: true))) }
    else @words << "has:#{value}"
    end
  end

  def due(value)
    now = Time.current
    case value
    when "overdue"    then filter { |s| s.where(completed: false).where("cards.due_date < ?", now) }
    when "complete"   then filter { |s| s.where(completed: true).where.not(due_date: nil) }
    when "incomplete" then filter { |s| s.where(completed: false).where.not(due_date: nil) }
    else
      days = days_in(value)
      return @words << "due:#{value}" unless days

      filter { |s| s.where(due_date: now..(now + days.days)) }
    end
  end

  # day/week/month/year, or a number of days (capped: see MAX_DAYS).
  def days_in(value)
    PERIODS[value] || (value.match?(/\A\d+\z/) && [value.to_i, MAX_DAYS].min)
  end

  def since(column, value)
    days = days_in(value)
    return @words << "#{column == :updated_at ? "edited" : "created"}:#{value}" unless days

    filter { |s| s.where(column => days.days.ago..) }
  end

  def member(value)
    users = if value.casecmp?("me")
              User.where(id: user.id)
            else
              User.where("users.name ILIKE ? OR users.email ILIKE ?", "#{sanitize(value)}%", "#{sanitize(value)}%")
            end
    filter { |s| s.where(id: CardMember.where(user_id: users.select(:id)).select(:card_id)) }
  end

  def label(value)
    labels = Label.where("labels.name ILIKE ?", like(value)).or(Label.where(color: value.downcase))
    filter { |s| s.where(id: CardLabel.where(label_id: labels.select(:id)).select(:card_id)) }
  end

  def filter(&block)
    @filters << block
  end

  def attachment_card_ids(images: false)
    scope = ActiveStorage::Attachment.where(record_type: "Card", name: "attachments")
    scope = scope.joins(:blob).where("active_storage_blobs.content_type LIKE 'image/%'") if images
    scope.select(:record_id)
  end

  def order(scope)
    case @sort
    when "edited"  then scope.reorder(updated_at: :desc, id: :desc)
    when "created" then scope.reorder(created_at: :desc, id: :desc)
    when "due"     then scope.reorder(Arel.sql("cards.due_date ASC NULLS LAST, cards.id DESC"))
    else
      # Trello's default is relevance: names that start with the search come
      # first, then the most recently updated.
      first = @words.first
      return scope.reorder(updated_at: :desc, id: :desc) unless first

      starts = Card.sanitize_sql_array(["CASE WHEN cards.title ILIKE ? THEN 0 ELSE 1 END", "#{sanitize(first)}%"])
      scope.reorder(Arel.sql("#{starts}, cards.updated_at DESC, cards.id DESC"))
    end
  end

  def unquote(value)
    value.delete_prefix('"').delete_suffix('"')
  end

  def like(value)
    "%#{sanitize(value)}%"
  end

  def sanitize(value)
    ActiveRecord::Base.sanitize_sql_like(value)
  end
end
