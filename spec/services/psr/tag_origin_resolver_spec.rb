require 'rails_helper'

RSpec.describe Psr::TagOriginResolver do
  describe '.resolve' do
    it 'maps canonical origin labels cleanly' do
      expect(described_class.resolve(['meta-ads'])).to have_attributes(
        origin_channel: 'meta_ads',
        origin_label: 'Meta Ads',
        source: 'meta',
        medium: 'cpc'
      )
      expect(described_class.resolve(['google-ads'])).to have_attributes(
        origin_channel: 'google_ads',
        origin_label: 'Google Ads',
        source: 'google',
        medium: 'cpc'
      )
      expect(described_class.resolve(['Indicação'])).to have_attributes(
        origin_channel: 'indicacao',
        origin_label: 'Indicação',
        source: 'indicacao',
        medium: 'referral'
      )
      expect(described_class.resolve(['Orgânico'])).to have_attributes(
        origin_channel: 'organico',
        origin_label: 'Orgânico',
        source: 'organico',
        medium: 'organic'
      )
      expect(described_class.resolve(['vivonapraia'])).to have_attributes(
        origin_channel: 'vivonapraia',
        origin_label: 'Vivo na Praia'
      )
    end

    it 'selects the highest priority canonical tag when multiple origin tags exist' do
      result = described_class.resolve(%w[site instagram google-ads])

      expect(result.origin_label).to eq('Google Ads')
    end

    it 'returns nil for blank or non-origin labels' do
      expect(described_class.resolve([])).to be_nil
      expect(described_class.resolve(%w[vip urgente link-rastreado])).to be_nil
    end
  end
end
