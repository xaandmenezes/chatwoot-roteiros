require 'rails_helper'

RSpec.describe CatalogPolicy, type: :policy do
  subject(:catalog_policy) { described_class }

  let(:account) { create(:account) }
  let(:administrator) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:catalog) { create(:catalog) }

  let(:administrator_context) do
    { user: administrator, account: account, account_user: administrator.account_users.find_by(account: account) }
  end
  let(:agent_context) do
    { user: agent, account: account, account_user: agent.account_users.find_by(account: account) }
  end
  let(:outsider_context) { { user: create(:user), account: account, account_user: nil } }

  permissions :index?, :show?, :download? do
    it 'allows account members and denies outsiders' do
      aggregate_failures do
        expect(subject).to permit(administrator_context, catalog)
        expect(subject).to permit(agent_context, catalog)
        expect(subject).not_to permit(outsider_context, catalog)
      end
    end
  end

  permissions :create?, :update?, :archive?, :unarchive? do
    it 'allows administrators only' do
      aggregate_failures do
        expect(subject).to permit(administrator_context, catalog)
        expect(subject).not_to permit(agent_context, catalog)
        expect(subject).not_to permit(outsider_context, catalog)
      end
    end
  end

  describe 'Scope' do
    it 'exposes the global library to account members only' do
      create(:catalog)

      expect(described_class::Scope.new(agent_context, Catalog).resolve.count).to eq(1)
      expect(described_class::Scope.new(outsider_context, Catalog).resolve).to be_empty
    end
  end
end
