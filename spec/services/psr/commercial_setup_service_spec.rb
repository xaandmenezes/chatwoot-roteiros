require 'rails_helper'

RSpec.describe Psr::CommercialSetupService do
  let(:account) { create(:account) }

  after { Redis::Alfred.delete("PSR_TEMP_DEF:#{account.id}:v1") }

  describe '.ensure_temperature_definition!' do
    it 'creates temperatura_lead list attribute with canonical values and creates zero labels or funnel stages' do
      expect do
        described_class.ensure_temperature_definition!(account)
      end.to change { account.custom_attribute_definitions.count }.by(1)
                                                                  .and(not_change(Label, :count))
                                                                  .and(not_change(Psr::FunnelStage, :count))

      definition = account.custom_attribute_definitions.find_by!(
        attribute_model: :conversation_attribute,
        attribute_key: 'temperatura_lead'
      )
      expect(definition.attribute_display_name).to eq('Temperatura do Lead')
      expect(definition).to be_list
      expect(definition.attribute_values).to eq(['morno', 'quente', 'muito quente'])
    end

    it 'is idempotent even when Redis cache is bypassed or unavailable' do
      described_class.ensure_temperature_definition!(account)
      Redis::Alfred.delete("PSR_TEMP_DEF:#{account.id}:v1")

      expect do
        described_class.ensure_temperature_definition!(account)
      end.not_to change(CustomAttributeDefinition, :count)

      allow(Redis::Alfred).to receive(:get).and_raise(Redis::CannotConnectError)
      allow(Redis::Alfred).to receive(:set).and_raise(Redis::CannotConnectError)

      expect do
        described_class.ensure_temperature_definition!(account)
      end.not_to change(CustomAttributeDefinition, :count)
    end

    it 'appends missing canonical values while preserving existing custom values' do
      definition = account.custom_attribute_definitions.create!(
        attribute_model: :conversation_attribute,
        attribute_key: 'temperatura_lead',
        attribute_display_name: 'Temperatura do Lead',
        attribute_display_type: :list,
        attribute_values: %w[quente vip]
      )

      described_class.ensure_temperature_definition!(account)

      expect(definition.reload.attribute_values).to eq(['quente', 'vip', 'morno', 'muito quente'])
    end
  end

  describe '.ensure_default_funnel_stages!' do
    it 'creates the 4 template funnel stages once and does not resurrect deleted stages' do
      expect do
        described_class.ensure_default_funnel_stages!(account)
      end.to change { account.psr_funnel_stages.count }.by(4)

      expect(account.psr_funnel_stages.ordered.pluck(:name, :slug, :role, :position)).to eq(
        [
          ['Novo Lead', 'novo-lead', 'lead', 0],
          ['Sondagem', 'sondagem', 'other', 1],
          ['Negociação', 'negociacao', 'open_quote', 2],
          ['Venda / Aguardando Pagamento', 'venda-aguardando-pagamento', 'converted', 3]
        ]
      )
      expect(account.reload.internal_attributes['psr_commercial_funnel_seeded']).to be(true)

      account.psr_funnel_stages.find_by!(slug: 'sondagem').destroy!

      expect do
        described_class.ensure_default_funnel_stages!(account)
      end.not_to(change { account.psr_funnel_stages.count })
    end

    it 'does not seed template stages if the account already has custom stages' do
      account.psr_funnel_stages.create!(name: 'Personalizado', role: 'lead', position: 0)

      expect do
        described_class.ensure_default_funnel_stages!(account)
      end.not_to(change { account.psr_funnel_stages.count })
    end
  end

  describe '.ensure_for_account!' do
    it 'provisions both temperature definition and default funnel stages' do
      described_class.ensure_for_account!(account)

      expect(account.custom_attribute_definitions.exists?(attribute_key: 'temperatura_lead')).to be(true)
      expect(account.psr_funnel_stages.count).to eq(4)
    end
  end

  describe '.aligned_teams and .ensure_teams!' do
    it 'matches existing teams by normalized alias and creates missing teams only via ensure_teams!' do
      sales_team = create(:team, account: account, name: 'Atendimento/Vendas')
      expect(described_class.aligned_teams(account)).to eq(sales: sales_team, post_sale: nil)

      teams = described_class.ensure_teams!(account)
      expect(teams[:sales]).to eq(sales_team)
      expect(teams[:post_sale]).to be_present
      expect(teams[:post_sale].name).to eq('pós-venda')
    end
  end
end
