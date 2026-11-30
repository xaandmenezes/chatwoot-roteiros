class Psr::AttributionLabels
  CTWA_MARKER_SPECS = [
    ['*LAL-CAR*', 'CTWA [LAL] Caraíva Normal x Balsa', 'lal_views_reels', 'lal_car', 'Caraíva'],
    ['*LAL-ROTA*', 'CTWA [LAL] Rota do Descobrimento', 'lal_views_reels', 'lal_rota', 'Rota do Descobrimento'],
    ['*LAL-DES*', 'CTWA [LAL] Desafio Espelho', 'lal_views_reels', 'lal_des', 'Desafio Espelho'],
    ['*LAL-ESP*', 'CTWA [LAL] Espelho Exclusive', 'lal_views_reels', 'lal_esp', 'Espelho Exclusive'],
    ['*RMK-CAR*', 'CTWA [RMK] Caraíva Normal x Balsa', 'rmk_site', 'rmk_car', 'Caraíva'],
    ['*RMK-ROTA*', 'CTWA [RMK] Rota do Descobrimento', 'rmk_site', 'rmk_rota', 'Rota do Descobrimento'],
    ['*RMK-DES*', 'CTWA [RMK] Desafio Espelho', 'rmk_site', 'rmk_des', 'Desafio Espelho'],
    ['*RMK-ESP*', 'CTWA [RMK] Espelho Exclusive', 'rmk_site', 'rmk_esp', 'Espelho Exclusive'],
    ['*RJ-CAR*', 'CTWA [RJ] Caraíva Normal x Balsa', 'captacao_rj', 'rj_car', 'Caraíva'],
    ['*RJ-ROTA*', 'CTWA [RJ] Rota do Descobrimento', 'captacao_rj', 'rj_rota', 'Rota do Descobrimento'],
    ['*RJ-DES*', 'CTWA [RJ] Desafio Espelho', 'captacao_rj', 'rj_des', 'Desafio Espelho'],
    ['*RJ-ESP*', 'CTWA [RJ] Espelho Exclusive', 'captacao_rj', 'rj_esp', 'Espelho Exclusive'],
    ['*SP-CAR*', 'CTWA [SP] Caraíva Normal x Balsa', 'captacao_sp', 'sp_car', 'Caraíva'],
    ['*SP-ROTA*', 'CTWA [SP] Rota do Descobrimento', 'captacao_sp', 'sp_rota', 'Rota do Descobrimento'],
    ['*SP-DES*', 'CTWA [SP] Desafio Espelho', 'captacao_sp', 'sp_des', 'Desafio Espelho'],
    ['*SP-ESP*', 'CTWA [SP] Espelho Exclusive', 'captacao_sp', 'sp_esp', 'Espelho Exclusive'],
    ['*MG-CAR*', 'CTWA [MG] Caraíva Normal x Balsa', 'captacao_mg', 'mg_car', 'Caraíva'],
    ['*MG-ROTA*', 'CTWA [MG] Rota do Descobrimento', 'captacao_mg', 'mg_rota', 'Rota do Descobrimento'],
    ['*MG-DES*', 'CTWA [MG] Desafio Espelho', 'captacao_mg', 'mg_des', 'Desafio Espelho'],
    ['*MG-ESP*', 'CTWA [MG] Espelho Exclusive', 'captacao_mg', 'mg_esp', 'Espelho Exclusive']
  ].freeze

  CAMPAIGN_LABELS = {
    'lal_views_reels' => 'Lookalike Views Reels',
    'rmk_site' => 'Remarketing Site',
    'captacao_rj' => 'Captação RJ',
    'captacao_sp' => 'Captação SP',
    'captacao_mg' => 'Captação MG',
    'bio_instagram' => 'Bio do Instagram'
  }.freeze

  CONTENT_LABELS = CTWA_MARKER_SPECS
                   .to_h { |_pattern, name, _campaign, content, _tour| [content, name.sub(/\ACTWA\s+/i, '')] }
                   .merge(
                     'cprj' => 'Rio de Janeiro (Estado RJ)',
                     'cpmg' => 'Minas Gerais (Estado MG)',
                     'cpsp' => 'São Paulo (Estado SP)'
                   )
                   .freeze

  PAID_MEDIUMS = %w[cpc ppc cpm paid paid_social paidsocial ads display shopping pmax].to_set.freeze
  META_SOURCES = %w[facebook fb instagram ig meta].to_set.freeze

  FRIENDLY_SOURCE_MAP = {
    'google' => 'Google',
    'google_ads' => 'Google Ads',
    'google-ads' => 'Google Ads',
    'google ads' => 'Google Ads',
    'tiktok' => 'TikTok',
    'tiktok_ads' => 'TikTok Ads',
    'tiktok-ads' => 'TikTok Ads',
    'tiktok ads' => 'TikTok Ads',
    'facebook' => 'Facebook',
    'fb' => 'Facebook',
    'meta' => 'Meta Ads',
    'meta_ads' => 'Meta Ads',
    'meta-ads' => 'Meta Ads',
    'meta ads' => 'Meta Ads',
    'instagram' => 'Instagram',
    'ig' => 'Instagram',
    'youtube' => 'YouTube',
    'yt' => 'YouTube',
    'whatsapp' => 'WhatsApp',
    'vivonapraia' => 'Vivo na Praia',
    'vivo na praia' => 'Vivo na Praia',
    'linktree' => 'Linktree',
    'site' => 'Site',
    'indicacao' => 'Indicação',
    'organico' => 'Orgânico',
    'parceria' => 'Parceria'
  }.freeze

  CHANNEL_FALLBACKS = {
    'tracked_link' => 'Link rastreado',
    'meta_ads' => 'Meta Ads'
  }.freeze

  class << self
    def friendly_campaign_label(slug)
      norm = slug.to_s.strip.presence
      return nil unless norm

      CAMPAIGN_LABELS[norm.downcase] || norm
    end

    def friendly_content_label(slug)
      norm = slug.to_s.strip.presence
      return nil unless norm

      CONTENT_LABELS[norm.downcase] || norm
    end

    def origin_label_for(source: nil, medium: nil, route_name: nil, origin_channel: nil)
      norm_source = source.to_s.strip.presence
      down_source = norm_source&.downcase
      norm_medium = medium.to_s.strip.downcase.tr('-', '_')

      paid_origin_label(down_source, norm_medium) ||
        special_source_label(down_source, norm_medium, route_name, origin_channel) ||
        norm_source ||
        route_name.to_s.strip.presence ||
        CHANNEL_FALLBACKS[origin_channel.to_s]
    end

    private

    def special_source_label(down_source, norm_medium, route_name, origin_channel)
      return 'Direct Instagram' if down_source == 'instagram' && norm_medium == 'direct'
      return route_name.to_s.strip if tracked_site_route?(down_source, route_name, origin_channel)

      FRIENDLY_SOURCE_MAP[down_source] if down_source
    end

    def paid_origin_label(down_source, norm_medium)
      return nil unless down_source && paid_medium?(norm_medium)
      return 'Google Ads' if down_source == 'google'
      return 'Meta Ads' if META_SOURCES.include?(down_source)
      return 'TikTok Ads' if down_source == 'tiktok'

      nil
    end

    def paid_medium?(norm_medium)
      return false if norm_medium.blank?

      PAID_MEDIUMS.include?(norm_medium) || PAID_MEDIUMS.include?(norm_medium.delete('_'))
    end

    def tracked_site_route?(down_source, route_name, origin_channel)
      origin_channel.to_s == 'tracked_link' && %w[site website].include?(down_source) && route_name.present?
    end
  end
end
