class Ryze::AdOriginExtractor
  PAID_GATE_KEYS = %w[ctwaClid sourceId sourceUrl adType].freeze
  SOURCE_HINT_KEYS = %w[sourceApp sourceUrl conversionSource entryPointApp].freeze
  INSTAGRAM_HINT = /(?:\binstagram\b|instagram\.com|\big\b|\Aig_|_ig\z)/i
  FACEBOOK_HINT = /(?:\bfacebook\b|facebook\.com|fb\.me|\bfb\b|\Afb_|_fb\z)/i
  MEDIA_TYPES = %w[image video].freeze

  Result = Data.define(:attribution_attributes, :referral_attributes)

  def self.extract(ad_origin, timestamp: nil)
    new(ad_origin, timestamp: timestamp).extract
  end

  def initialize(ad_origin, timestamp: nil)
    @raw = normalize_hash(ad_origin)
    @timestamp = timestamp
  end

  def extract
    return unless paid_ad?

    Result.new(
      attribution_attributes: build_attribution_attributes,
      referral_attributes: build_referral_attributes
    )
  end

  def paid_ad?
    return false unless @raw

    PAID_GATE_KEYS.any? { |key| string_value(key).present? }
  end

  private

  def normalize_hash(value)
    hash = if value.is_a?(ActionController::Parameters)
             value.to_unsafe_h
           elsif value.is_a?(Hash)
             value
           end
    return unless hash

    hash.transform_keys(&:to_s)
  end

  def build_attribution_attributes
    source_id = string_value('sourceId')

    {
      origin_channel: 'meta_ads',
      origin_source: infer_origin_source,
      origin_medium: 'cpc',
      origin_campaign: string_value('title') || source_id,
      origin_content: source_id,
      ctwa_clid: string_value('ctwaClid'),
      ad_id: source_id,
      ad_url: sanitize_url(string_value('sourceUrl')),
      touched_at: resolved_timestamp_iso
    }.compact
  end

  def build_referral_attributes
    media_type = normalized_media_type
    media_url = sanitize_url(string_value('mediaUrl'))
    original_image_url = sanitize_url(string_value('originalImageUrl'))
    greeting = string_value('greetingMessageBody')

    {
      'source_url' => sanitize_url(string_value('sourceUrl')),
      'source_type' => string_value('sourceType')&.downcase == 'post' ? 'post' : 'ad',
      'headline' => string_value('title'),
      'body' => string_value('body'),
      'ctwa_clid' => string_value('ctwaClid'),
      'source_id' => string_value('sourceId'),
      'welcome_message' => greeting ? { 'text' => greeting } : nil
    }.merge(referral_media_attributes(media_type, media_url, original_image_url)).compact
  end

  def referral_media_attributes(media_type, media_url, original_image_url)
    {
      'media_type' => media_type,
      'image_url' => media_type == 'image' ? (original_image_url || media_url) : nil,
      'video_url' => media_type == 'video' ? media_url : nil,
      'media_url' => media_url,
      'thumbnail_url' => sanitize_url(string_value('thumbnailUrl')) || original_image_url
    }
  end

  def infer_origin_source
    SOURCE_HINT_KEYS.each do |key|
      hint = string_value(key)
      next unless hint

      return 'instagram' if hint.match?(INSTAGRAM_HINT)
      return 'facebook' if hint.match?(FACEBOOK_HINT)
    end

    'meta'
  end

  def normalized_media_type
    value = string_value('mediaType')&.downcase
    value if MEDIA_TYPES.include?(value)
  end

  def string_value(key)
    @raw[key].strip.presence if @raw[key].is_a?(String)
  end

  def sanitize_url(value)
    return unless value

    uri = URI.parse(value)
    return unless uri.is_a?(URI::HTTP) && uri.host.present?

    uri.to_s
  rescue URI::InvalidURIError
    nil
  end

  def resolved_timestamp_iso
    parsed = if @timestamp.respond_to?(:utc)
               @timestamp.utc
             elsif @timestamp.is_a?(String) && @timestamp.present?
               Time.iso8601(@timestamp).utc
             end
    (parsed || Time.current.utc).iso8601
  rescue ArgumentError
    Time.current.utc.iso8601
  end
end
