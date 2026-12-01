require 'rails_helper'

RSpec.describe StickerPolicy, type: :policy do
  subject(:sticker_policy) { described_class }

  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:administrator) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:other_admin) { create(:user, :administrator, account: other_account) }
  let(:sticker) { create(:sticker, account: account) }
  let(:other_sticker) { create(:sticker, account: other_account) }

  let(:administrator_context) do
    { user: administrator, account: account, account_user: administrator.account_users.find_by(account: account) }
  end
  let(:agent_context) do
    { user: agent, account: account, account_user: agent.account_users.find_by(account: account) }
  end
  let(:other_admin_context) do
    { user: other_admin, account: account, account_user: nil }
  end
  let(:outsider_context) { { user: create(:user), account: account, account_user: nil } }

  permissions :index? do
    it 'allows account members and denies outsiders' do
      aggregate_failures do
        expect(subject).to permit(administrator_context, Sticker)
        expect(subject).to permit(agent_context, Sticker)
        expect(subject).not_to permit(outsider_context, Sticker)
      end
    end
  end

  permissions :show?, :download? do
    it 'allows same-account members and denies cross-account records or outsiders' do
      aggregate_failures do
        expect(subject).to permit(administrator_context, sticker)
        expect(subject).to permit(agent_context, sticker)
        expect(subject).not_to permit(administrator_context, other_sticker)
        expect(subject).not_to permit(other_admin_context, sticker)
        expect(subject).not_to permit(outsider_context, sticker)
      end
    end
  end

  permissions :create?, :update_settings? do
    it 'allows account administrators only' do
      aggregate_failures do
        expect(subject).to permit(administrator_context, Sticker)
        expect(subject).not_to permit(agent_context, Sticker)
        expect(subject).not_to permit(outsider_context, Sticker)
      end
    end
  end

  permissions :update?, :archive?, :unarchive? do
    it 'allows same-account administrators only' do
      aggregate_failures do
        expect(subject).to permit(administrator_context, sticker)
        expect(subject).not_to permit(administrator_context, other_sticker)
        expect(subject).not_to permit(agent_context, sticker)
        expect(subject).not_to permit(other_admin_context, sticker)
        expect(subject).not_to permit(outsider_context, sticker)
      end
    end
  end

  describe 'Scope' do
    it 'scopes stickers to the current account for members and none for outsiders' do
      sticker
      other_sticker

      expect(described_class::Scope.new(agent_context, Sticker).resolve).to contain_exactly(sticker)
      expect(described_class::Scope.new(outsider_context, Sticker).resolve).to be_empty
    end
  end
end
