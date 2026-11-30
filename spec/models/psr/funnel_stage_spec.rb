require 'rails_helper'

RSpec.describe Psr::FunnelStage do
  let(:account) { create(:account) }

  describe 'normalization and validations' do
    it 'normalizes slug from name when blank and deduplicates label_titles' do
      stage = described_class.create!(
        account: account,
        name: '  Em Orçamento  ',
        role: 'open_quote',
        label_titles: [' Orçamento ', 'orçamento', '', nil, 'em-negociacao']
      )

      expect(stage.name).to eq('Em Orçamento')
      expect(stage.slug).to eq('em-orcamento')
      expect(stage.color).to eq('#6366f1')
      expect(stage.position).to eq(0)
      expect(stage.label_titles).to eq(%w[orçamento em-negociacao])
    end

    it 'enforces unique slug per account and valid role/position' do
      described_class.create!(account: account, name: 'Lead', slug: 'lead', role: 'lead')

      duplicate = described_class.new(account: account, name: 'Lead 2', slug: 'lead', role: 'lead')
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:slug]).to be_present

      other_account_stage = described_class.new(account: create(:account), name: 'Lead', slug: 'lead', role: 'lead')
      expect(other_account_stage).to be_valid

      invalid_role = described_class.new(account: account, name: 'Bad', role: 'unknown')
      expect(invalid_role).not_to be_valid
      expect(invalid_role.errors[:role]).to be_present

      negative_pos = described_class.new(account: account, name: 'Neg', position: -1)
      expect(negative_pos).not_to be_valid
      expect(negative_pos.errors[:position]).to be_present
    end
  end

  describe 'scopes and associations' do
    it 'orders by position and filters active stages' do
      s2 = described_class.create!(account: account, name: 'Second', position: 2, active: true)
      s1 = described_class.create!(account: account, name: 'First', position: 1, active: true)
      described_class.create!(account: account, name: 'Inactive', position: 0, active: false)

      expect(account.psr_funnel_stages.active.ordered).to eq([s1, s2])
    end
  end
end
