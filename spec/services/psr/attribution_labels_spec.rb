require 'rails_helper'

RSpec.describe Psr::AttributionLabels do
  describe '.friendly_campaign_label' do
    it 'maps known campaign slugs and passes unknown or blank values safely' do
      expect(described_class.friendly_campaign_label('lal_views_reels')).to eq('Lookalike Views Reels')
      expect(described_class.friendly_campaign_label('CAPTACAO_RJ')).to eq('Captação RJ')
      expect(described_class.friendly_campaign_label('Seguro Viagem')).to eq('Seguro Viagem')
      expect(described_class.friendly_campaign_label('  ')).to be_nil
      expect(described_class.friendly_campaign_label(nil)).to be_nil
    end
  end

  describe '.friendly_content_label' do
    it 'maps CTWA marker content slugs and state slugs' do
      expect(described_class.friendly_content_label('lal_car')).to eq('[LAL] Caraíva Normal x Balsa')
      expect(described_class.friendly_content_label('cprj')).to eq('Rio de Janeiro (Estado RJ)')
      expect(described_class.friendly_content_label('post-123')).to eq('post-123')
      expect(described_class.friendly_content_label('')).to be_nil
    end
  end

  describe '.origin_label_for' do
    it 'maps paid and social origin labels' do
      expect(described_class.origin_label_for(source: 'google', medium: 'cpc')).to eq('Google Ads')
      expect(described_class.origin_label_for(source: 'instagram', medium: 'paid-social')).to eq('Meta Ads')
      expect(described_class.origin_label_for(source: 'tiktok', medium: 'cpc')).to eq('TikTok Ads')
      expect(described_class.origin_label_for(source: 'instagram', medium: 'direct')).to eq('Direct Instagram')
    end

    it 'maps tracked route, organic, and channel fallback labels' do
      expect(described_class.origin_label_for(source: 'site', route_name: 'Site PSR', origin_channel: 'tracked_link')).to eq('Site PSR')
      expect(described_class.origin_label_for(source: 'site', medium: 'website', origin_channel: 'site')).to eq('Site')
      expect(described_class.origin_label_for(source: 'vivonapraia', medium: 'referral')).to eq('Vivo na Praia')
      expect(described_class.origin_label_for(route_name: 'Ilha Grande', origin_channel: 'tracked_link')).to eq('Ilha Grande')
      expect(described_class.origin_label_for(origin_channel: 'tracked_link')).to eq('Link rastreado')
    end
  end
end
