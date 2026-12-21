class Psr::TextRuleMatcher
  MAX_CANDIDATE_LENGTH = 4000

  Match = Data.define(
    :name,
    :rule_type,
    :pattern,
    :match_mode,
    :source,
    :medium,
    :campaign,
    :content,
    :passeio,
    :target_category,
    :priority
  )

  CTWA_RULES = Psr::AttributionLabels::CTWA_MARKER_SPECS.map do |pattern, name, campaign, content, target_category|
    {
      name: name,
      rule_type: 'text_marker',
      pattern: pattern,
      match_mode: 'contains',
      source: 'meta',
      medium: 'cpc',
      campaign: campaign,
      content: content,
      passeio: target_category,
      target_category: target_category,
      priority: 5
    }
  end.freeze

  EXTRA_RULES = [
    {
      name: 'Marcador CTWA *CPRJ*',
      rule_type: 'text_marker',
      pattern: '*CPRJ*',
      match_mode: 'contains',
      source: 'meta',
      medium: 'cpc',
      campaign: nil,
      content: 'cprj',
      passeio: nil,
      target_category: nil,
      priority: 10
    },
    {
      name: 'Marcador CTWA *CPMG*',
      rule_type: 'text_marker',
      pattern: '*CPMG*',
      match_mode: 'contains',
      source: 'meta',
      medium: 'cpc',
      campaign: nil,
      content: 'cpmg',
      passeio: nil,
      target_category: nil,
      priority: 11
    },
    {
      name: 'Marcador CTWA *CPSP*',
      rule_type: 'text_marker',
      pattern: '*CPSP*',
      match_mode: 'contains',
      source: 'meta',
      medium: 'cpc',
      campaign: nil,
      content: 'cpsp',
      passeio: nil,
      target_category: nil,
      priority: 12
    },
    {
      name: 'Frase Direct Instagram',
      rule_type: 'text_phrase',
      pattern: 'vim do Direct do Instagram',
      match_mode: 'contains',
      source: 'instagram',
      medium: 'direct',
      campaign: nil,
      content: nil,
      passeio: nil,
      target_category: nil,
      priority: 20
    },
    {
      name: 'Frase Bio Instagram',
      rule_type: 'text_phrase',
      pattern: 'vim pelo Instagram',
      match_mode: 'contains',
      source: 'instagram',
      medium: 'bio',
      campaign: nil,
      content: nil,
      passeio: nil,
      target_category: nil,
      priority: 25
    },
    {
      name: 'Frase Site PSR',
      rule_type: 'text_phrase',
      pattern: 'vim pelo Site',
      match_mode: 'contains',
      source: 'site',
      medium: 'website',
      campaign: nil,
      content: nil,
      passeio: nil,
      target_category: nil,
      priority: 30
    },
    {
      name: 'Frase TikTok',
      rule_type: 'text_phrase',
      pattern: 'vim pelo TikTok',
      match_mode: 'contains',
      source: 'tiktok',
      medium: 'bio',
      campaign: nil,
      content: nil,
      passeio: nil,
      target_category: nil,
      priority: 35
    },
    {
      name: 'Frase Vivo na Praia',
      rule_type: 'text_phrase',
      pattern: 'vim do @vivonapraia',
      match_mode: 'contains',
      source: 'vivonapraia',
      medium: 'referral',
      campaign: nil,
      content: nil,
      passeio: nil,
      target_category: nil,
      priority: 40
    }
  ].freeze

  DEFAULT_RULES = (CTWA_RULES + EXTRA_RULES).sort_by { |rule| rule[:priority] }.freeze
  CTWA_MARKER_RULES = DEFAULT_RULES.select { |rule| rule[:rule_type] == 'text_marker' }.freeze

  def self.match(text)
    match_from(text, DEFAULT_RULES)
  end

  def self.match_ctwa(text)
    match_from(text, CTWA_MARKER_RULES)
  end

  def self.match_from(text, rules)
    return nil if text.blank?

    candidate = text.to_s.first(MAX_CANDIDATE_LENGTH).downcase
    matched = rules.find { |rule| candidate.include?(rule[:pattern].downcase) }
    return nil unless matched

    Match.new(**matched)
  end
  private_class_method :match_from
end
