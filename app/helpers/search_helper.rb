module SearchHelper
  # The search dropdown's Recent boards: like Trello's, the boards you last
  # viewed; in a brand-new session, the most recently updated ones instead.
  def search_recent_boards
    recently_viewed_boards.first(4).presence ||
      current_user.open_boards.order(updated_at: :desc).limit(4)
                  .includes(avatar_attachment: :blob, background_attachment: :blob).to_a
  end

  # The query with `token` toggled, the way Trello's search chips edit the
  # query: on adds it, off removes it. `exclusive` (a Regexp) removes any
  # other token of the same kind first, so "Last week" replaces "Last month".
  def search_query_toggling(query, token, exclusive: nil)
    tokens = query.to_s.scan(CardSearch::TOKEN)
    if tokens.any? { |t| t.casecmp?(token) }
      tokens.reject { |t| t.casecmp?(token) }.join(" ")
    else
      tokens = tokens.grep_v(exclusive) if exclusive
      (tokens + [token]).join(" ")
    end
  end

  def search_token_on?(query, token)
    query.to_s.scan(CardSearch::TOKEN).any? { |t| t.casecmp?(token) }
  end

  # The query with every operator taken out (Trello's "Clear all filters").
  # A quoted phrase keeps its quotes: without them it's separate words.
  def search_query_without_operators(query)
    CardSearch.new(current_user, query).plain_query
  end

  # A sidebar chip: a link to the query with its operator toggled.
  def search_chip(query, label, token, exclusive: nil, &block)
    on = search_token_on?(query, token)
    link_to search_path(q: search_query_toggling(query, token, exclusive: exclusive)),
            "aria-pressed": on.to_s,
            class: "inline-flex items-center gap-1.5 max-w-full text-sm px-2.5 py-1 rounded-full border transition-colors " \
                   "#{on ? "bg-brand-100 border-brand-600 text-brand-fg font-medium" : "bg-surface-0 border-line text-ink-700 hover:bg-surface-100"} " \
                   "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-700" do
      safe_join([(on ? tag.i(class: "fa-solid fa-check text-[10px]", "aria-hidden": true) : nil), block ? capture(&block) : nil, tag.span(label, class: "truncate")].compact)
    end
  end

  # A card description as one line of plain text (descriptions are rich text).
  # strip_tags leaves nothing where a tag was, so the end of a block or a line
  # break gets a space first.
  def search_description_snippet(card, length: 160)
    spaced = card.description.to_s.gsub(%r{</(?:p|h[1-6]|li|blockquote|pre)>|<[bh]r\s*/?>}i, '\0 ')
    text = strip_tags(spaced).squish
    text.present? ? truncate(text, length: length) : nil
  end
end
