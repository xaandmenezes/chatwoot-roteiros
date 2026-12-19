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

  it 'returns no cards and zero totalMatching when all leads are active within min_hours' do
    create(:conversation, account: account, inbox: inbox, last_activity_at: 2.days.ago)

    result = described_class.new(account: account, user: admin).fetch(mode: 'inactive_weekly', min_hours: 168)

    expect(result['cards']).to be_empty
    expect(result['totalMatching']).to eq(0)
  end

  it 'keeps inactive leads visible when recent leads exceed MAX_CONVERSATIONS' do
    stub_const('Viari::FollowUpQuery::MAX_CONVERSATIONS', 2)
    create(:conversation, account: account, inbox: inbox, last_activity_at: 1.hour.ago)
    create(:conversation, account: account, inbox: inbox, last_activity_at: 2.hours.ago)
    create(:conversation, account: account, inbox: inbox, last_activity_at: 3.hours.ago)
    inactive = create(:conversation, account: account, inbox: inbox, last_activity_at: 9.days.ago)

    result = described_class.new(account: account, user: admin).fetch(mode: 'inactive_weekly', min_hours: 168)

    expect(result['cards'].map { |card| card['conversationId'] }).to eq([inactive.display_id])
    expect(result['totalMatching']).to eq(1)
  end

  it 'keeps stale team replies visible without counting recent team replies in totalMatching' do
    stale_team = create(:conversation, account: account, inbox: inbox, last_activity_at: 1.hour.ago)
    create(:message, account: account, inbox: inbox, conversation: stale_team, message_type: :outgoing, created_at: 8.days.ago)
    create(:message, account: account, inbox: inbox, conversation: stale_team, message_type: :incoming, created_at: 1.hour.ago)
    recent_team = create(:conversation, account: account, inbox: inbox, last_activity_at: 1.hour.ago)
    create(:message, account: account, inbox: inbox, conversation: recent_team, message_type: :outgoing, created_at: 1.hour.ago)

    result = described_class.new(account: account, user: admin)
                            .fetch(basis: 'team_message', mode: 'inactive_weekly', min_hours: 168)

    expect(result['cards'].map { |card| card['conversationId'] }).to eq([stale_team.display_id])
    expect(result['totalMatching']).to eq(1)
  end

  it 'does not apply the default 24h cutoff when last_activity_before is provided' do
    recent = create(:conversation, account: account, inbox: inbox, last_activity_at: 2.hours.ago)
    tomorrow = (Time.zone.today + 1.day).iso8601

    result = described_class.new(account: account, user: admin).fetch(last_activity_before: tomorrow)

    expect(result['cards'].map { |card| card['conversationId'] }).to eq([recent.display_id])
    expect(result['totalMatching']).to eq(1)
  end
end
