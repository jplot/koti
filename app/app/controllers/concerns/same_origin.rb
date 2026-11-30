# frozen_string_literal: true

# Refuses writes a page of another origin sends, and bodies that are not JSON.
module SameOrigin
  extend ActiveSupport::Concern

  included do
    before_action :refuse_foreign_write, unless: -> { request.get? || request.head? }
  end

  private

  def refuse_foreign_write
    if foreign_origin?
      head :forbidden
    elsif request.content_length.to_i.positive? && request.media_type != 'application/json'
      head :unsupported_media_type
    end
  end

  # Sec-Fetch-Site ignores the scheme a TLS proxy hides; Origin only serves clients that do not send it.
  def foreign_origin?
    site = request.headers['Sec-Fetch-Site']
    return %w[same-origin none].exclude?(site) if site

    request.origin.present? && request.origin != request.base_url
  end
end
