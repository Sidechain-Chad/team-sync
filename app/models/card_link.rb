# A link attached to a card (Trello's Attach > "Search or paste a link").
# Only http(s): the URL is rendered as an href, so anything else (javascript:,
# data:) is refused at the model.
class CardLink < ApplicationRecord
  belongs_to :card, counter_cache: :links_count
  belongs_to :user, optional: true

  before_validation :add_scheme

  validates :url, presence: true, length: { maximum: 2048 }
  validates :title, length: { maximum: 255 }
  validate :http_url

  def display_name
    title.presence || url.sub(%r{\Ahttps?://}i, "")
  end

  private

  # "example.com/spec" means https://example.com/spec, as in Trello.
  def add_scheme
    self.url = url.to_s.strip
    self.url = "https://#{url}" if url.present? && url !~ /\A[a-z][a-z0-9+.-]*:/i
  end

  def http_url
    return if url.blank?
    uri = URI.parse(url)
    errors.add(:url, "must be a web address (http or https)") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:url, "isn't a valid web address")
  end
end
