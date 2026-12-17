require 'rails_helper'

RSpec.describe Inbox, type: :model do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:team) { create(:team, account: account, name: 'atendimento') }
  let(:foreign_team) { create(:team, account: other_account, name: 'outro') }

  describe 'team visibility settings' do
    it 'accepts a default_team from the same account and rejects teams from another account' do
      inbox = build(:inbox, account: account, default_team: team, restrict_visibility_by_team: true)
      expect(inbox).to be_valid

      inbox.default_team = foreign_team
      expect(inbox).not_to be_valid
      expect(inbox.errors[:default_team_id]).to be_present
    end

    it 'nullifies default_team_id when the team is destroyed' do
      inbox = create(:inbox, account: account, default_team: team)
      team.destroy!

      expect(inbox.reload.default_team_id).to be_nil
    end
  end
end
