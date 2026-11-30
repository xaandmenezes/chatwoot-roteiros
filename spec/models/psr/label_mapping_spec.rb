require 'rails_helper'

RSpec.describe Psr::LabelMapping do
  let(:account) { create(:account) }

  describe 'normalization and validations' do
    it 'strips and downcases label_title and trims string fields' do
      mapping = described_class.create!(
        account: account,
        label_title: '  Caraíva-VIP ',
        mapping_type: 'origin',
        canonical_value: '  Instagram VIP  ',
        origin_channel: ' instagram ',
        utm_source: ' instagram ',
        utm_medium: ' organic ',
        priority: 5
      )

      expect(mapping.label_title).to eq('caraíva-vip')
      expect(mapping.canonical_value).to eq('Instagram VIP')
      expect(mapping.origin_channel).to eq('instagram')
      expect(mapping.utm_source).to eq('instagram')
      expect(mapping.utm_medium).to eq('organic')
      expect(mapping.priority).to eq(5)
    end

    it 'clears origin-specific fields when mapping_type is not origin' do
      mapping = described_class.create!(
        account: account,
        label_title: 'caraiva',
        mapping_type: 'origin',
        canonical_value: 'Instagram',
        origin_channel: 'instagram',
        utm_source: 'instagram',
        utm_medium: 'social'
      )

      mapping.update!(mapping_type: 'passeio', canonical_value: 'Caraíva')

      expect(mapping.origin_channel).to be_nil
      expect(mapping.utm_source).to be_nil
      expect(mapping.utm_medium).to be_nil
    end

    it 'enforces uniqueness per account and mapping_type, while allowing cross-type or cross-account reuse' do
      described_class.create!(
        account: account,
        label_title: 'caraiva',
        mapping_type: 'passeio',
        canonical_value: 'Caraíva'
      )

      duplicate = described_class.new(
        account: account,
        label_title: 'CARAIVA',
        mapping_type: 'passeio',
        canonical_value: 'Outro'
      )
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:label_title]).to be_present

      same_title_diff_type = described_class.new(
        account: account,
        label_title: 'caraiva',
        mapping_type: 'origin',
        canonical_value: 'Site Caraíva'
      )
      expect(same_title_diff_type).to be_valid

      other_account_mapping = described_class.new(
        account: create(:account),
        label_title: 'caraiva',
        mapping_type: 'passeio',
        canonical_value: 'Caraíva'
      )
      expect(other_account_mapping).to be_valid
    end

    it 'rejects unsupported mapping_type and negative priority' do
      invalid_type = described_class.new(
        account: account,
        label_title: 'tag',
        mapping_type: 'unknown',
        canonical_value: 'X'
      )
      expect(invalid_type).not_to be_valid
      expect(invalid_type.errors[:mapping_type]).to be_present

      invalid_priority = described_class.new(
        account: account,
        label_title: 'tag',
        mapping_type: 'origin',
        canonical_value: 'X',
        priority: -1
      )
      expect(invalid_priority).not_to be_valid
      expect(invalid_priority.errors[:priority]).to be_present
    end
  end
end
