require 'rails_helper'

RSpec.describe Viari::FollowUpFunnelService do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:inbox) { create(:inbox, account: account) }

  it 'buckets inactive leads into 1 week, 2 weeks, and +2 weeks in inactive_weekly mode' do
    c1 = create(:conversation, account: account, inbox: inbox, last_activity_at: 9.days.ago)
    c2 = create(:conversation, account: account, inbox: inbox, last_activity_at: 16.days.ago)
    c3 = create(:conversation, account: account, inbox: inbox, last_activity_at: 25.days.ago)

    result = described_class.new(account: account, user: admin).fetch(mode: 'inactive_weekly', min_hours: 168)
    buckets_by_id = result['cards'].to_h { |card| [card['conversationId'], card['bucket']] }

    expect(buckets_by_id[c1.display_id]).to eq('w1')
    expect(buckets_by_id[c2.display_id]).to eq('w2')
    expect(buckets_by_id[c3.display_id]).to eq('w2_plus')
  end
end
