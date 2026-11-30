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

    it 'prefers active account Psr::LabelMapping origin mappings over CANONICAL_TAGS and memoizes per instance' do
      account = create(:account)
      Psr::LabelMapping.create!(
        account: account,
        label_title: 'meta-ads',
        mapping_type: 'origin',
        canonical_value: 'Meta Ads Custom',
        origin_channel: 'meta_custom',
        utm_source: 'meta_br',
        utm_medium: 'paid_social',
        priority: 1,
        active: true
      )
      Psr::LabelMapping.create!(
        account: account,
        label_title: 'parceiro-hotel',
        mapping_type: 'origin',
        canonical_value: 'Hotel Parceiro',
        origin_channel: 'parceria_hotel',
        utm_source: 'hotel_x',
        utm_medium: 'referral',
        priority: 3,
        active: true
      )
      Psr::LabelMapping.create!(
        account: account,
        label_title: 'desativado',
        mapping_type: 'origin',
        canonical_value: 'Desativado',
        priority: 1,
        active: false
      )

      resolver = described_class.new(account: account)
      expect(resolver.resolve(['meta-ads'])).to have_attributes(
        origin_channel: 'meta_custom',
        origin_label: 'Meta Ads Custom',
        source: 'meta_br',
        medium: 'paid_social',
        priority: 1
      )
      expect(resolver.resolve(%w[parceiro-hotel desativado])).to have_attributes(
        origin_channel: 'parceria_hotel',
        origin_label: 'Hotel Parceiro'
      )

      allow(account.psr_label_mappings).to receive(:active)
      expect(resolver.resolve(['parceiro-hotel']).origin_label).to eq('Hotel Parceiro')
      expect(account.psr_label_mappings).not_to have_received(:active)

      other_account = create(:account)
      expect(described_class.resolve(['parceiro-hotel'], account: other_account)).to be_nil
      expect(described_class.resolve(['meta-ads'], account: other_account).origin_label).to eq('Meta Ads')
    end
  end
end
