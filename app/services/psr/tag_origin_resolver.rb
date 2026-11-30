class Psr::TagOriginResolver
  Result = Data.define(:tag, :origin_channel, :origin_label, :source, :medium, :priority)

  CANONICAL_TAGS = {
    'anuncio' => { origin_channel: 'paid_ads', origin_label: 'Anúncio', source: 'anuncio', medium: 'cpc', priority: 1 },
    'google ads' => { origin_channel: 'google_ads', origin_label: 'Google Ads', source: 'google', medium: 'cpc', priority: 2 },
    'googleads' => { origin_channel: 'google_ads', origin_label: 'Google Ads', source: 'google', medium: 'cpc', priority: 2 },
    'google' => { origin_channel: 'google', origin_label: 'Google', source: 'google', medium: nil, priority: 3 },
    'tiktok ads' => { origin_channel: 'tiktok_ads', origin_label: 'TikTok Ads', source: 'tiktok', medium: 'cpc', priority: 4 },
    'tiktokads' => { origin_channel: 'tiktok_ads', origin_label: 'TikTok Ads', source: 'tiktok', medium: 'cpc', priority: 4 },
    'meta ads' => { origin_channel: 'meta_ads', origin_label: 'Meta Ads', source: 'meta', medium: 'cpc', priority: 5 },
    'metaads' => { origin_channel: 'meta_ads', origin_label: 'Meta Ads', source: 'meta', medium: 'cpc', priority: 5 },
    'meta' => { origin_channel: 'meta_ads', origin_label: 'Meta Ads', source: 'meta', medium: 'cpc', priority: 5 },
    'tiktok' => { origin_channel: 'tiktok', origin_label: 'TikTok', source: 'tiktok', medium: nil, priority: 6 },
    'facebook' => { origin_channel: 'facebook', origin_label: 'Facebook', source: 'facebook', medium: nil, priority: 7 },
    'instagram' => { origin_channel: 'instagram', origin_label: 'Instagram', source: 'instagram', medium: nil, priority: 10 },
    'direct' => { origin_channel: 'instagram', origin_label: 'Direct Instagram', source: 'instagram', medium: 'direct', priority: 11 },
    'direct instagram' => { origin_channel: 'instagram', origin_label: 'Direct Instagram', source: 'instagram', medium: 'direct', priority: 11 },
    'directinstagram' => { origin_channel: 'instagram', origin_label: 'Direct Instagram', source: 'instagram', medium: 'direct', priority: 11 },
    'site' => { origin_channel: 'site', origin_label: 'Site', source: 'site', medium: 'website', priority: 12 },
    'indicacao' => { origin_channel: 'indicacao', origin_label: 'Indicação', source: 'indicacao', medium: 'referral', priority: 13 },
    'vivonapraia' => { origin_channel: 'vivonapraia', origin_label: 'Vivo na Praia', source: 'vivonapraia', medium: 'referral', priority: 14 },
    'vivo na praia' => { origin_channel: 'vivonapraia', origin_label: 'Vivo na Praia', source: 'vivonapraia', medium: 'referral', priority: 14 },
    'linktree' => { origin_channel: 'linktree', origin_label: 'Linktree', source: 'linktree', medium: nil, priority: 15 },
    'parceria' => { origin_channel: 'parceria', origin_label: 'Parceria', source: 'parceria', medium: 'referral', priority: 16 },
    'parceiro' => { origin_channel: 'parceria', origin_label: 'Parceria', source: 'parceria', medium: 'referral', priority: 16 },
    'parceiros' => { origin_channel: 'parceria', origin_label: 'Parceria', source: 'parceria', medium: 'referral', priority: 16 },
    'organico' => { origin_channel: 'organico', origin_label: 'Orgânico', source: 'organico', medium: 'organic', priority: 17 },
    'whatsapp' => { origin_channel: 'whatsapp', origin_label: 'WhatsApp', source: 'whatsapp', medium: nil, priority: 18 },
    'youtube' => { origin_channel: 'youtube', origin_label: 'YouTube', source: 'youtube', medium: nil, priority: 19 }
  }.freeze

  def self.resolve(labels, account: nil)
    new(account: account).resolve(labels)
  end

  def initialize(account: nil)
    @account = account
  end

  def resolve(labels)
    candidates = Array(labels).filter_map { |raw_label| resolve_label(raw_label) }
    return nil if candidates.empty?

    candidates.min_by { |candidate| [candidate.priority, candidate.origin_label] }
  end

  private

  def resolve_label(raw_label)
    tag = raw_label.to_s.strip
    return nil if tag.blank?

    normalized = normalize_text(tag)
    mapping = resolve_custom_mapping(normalized, tag) || CANONICAL_TAGS[normalized]
    return nil unless mapping

    Result.new(tag: tag, **mapping)
  end

  def resolve_custom_mapping(normalized, tag)
    return nil unless @account

    custom_origin_mappings[:exact][tag.downcase] || custom_origin_mappings[:normalized][normalized]
  end

  def custom_origin_mappings
    return @custom_origin_mappings if defined?(@custom_origin_mappings)

    @custom_origin_mappings = load_custom_origin_mappings
  end

  def load_custom_origin_mappings
    exact = {}
    normalized = {}

    @account.psr_label_mappings.active.where(mapping_type: 'origin').order(priority: :asc, id: :asc).each do |mapping|
      attrs = mapping_attributes(mapping)
      exact[mapping.label_title] ||= attrs
      normalized[normalize_text(mapping.label_title)] ||= attrs
    end

    { exact: exact, normalized: normalized }
  end

  def mapping_attributes(mapping)
    {
      origin_channel: mapping.origin_channel,
      origin_label: mapping.canonical_value,
      source: mapping.utm_source,
      medium: mapping.utm_medium,
      priority: mapping.priority
    }
  end

  def normalize_text(text)
    ActiveSupport::Inflector.transliterate(text.to_s)
                            .downcase
                            .strip
                            .tr('-_', '  ')
                            .gsub(/\s+/, ' ')
  end
end
