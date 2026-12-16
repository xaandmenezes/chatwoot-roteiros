require 'rails_helper'

RSpec.describe Psr::BacklogCleanup::Rollback do
  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account, webhook_url: 'https://ryze-bridge.example.test/wh') }
  let!(:inbox) { channel_api.reload.inbox }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let(:reference_at) { Time.iso8601('2026-12-16T18:00:00Z') }
  let(:batch_id) { 'psr-rollback-spec-01' }

  def seed_cleaned_conversation(assignee: nil, old_ts: (reference_at - 15.days).change(usec: 0), batch: batch_id)
    contact = create(:contact, account: account)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox)
    conv = create(
      :conversation,
      account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
      status: :open, assignee: assignee, additional_attributes: { 'umbler_historical_import' => true }
    )
    msg = create(:message, account: account, inbox: inbox, conversation: conv,
                           sender: agent, message_type: :outgoing, private: false, content: 'Catálogo enviado')
    msg.update_columns(created_at: old_ts, updated_at: old_ts) # rubocop:disable Rails/SkipsModelValidations
    # rubocop:disable Rails/SkipsModelValidations
    conv.update_columns(last_activity_at: old_ts, waiting_since: old_ts, status_changed_at: old_ts, updated_at: old_ts)
    # rubocop:enable Rails/SkipsModelValidations

    Psr::BacklogCleanup::Runner.new(
      account: account, inbox: inbox, dry_run: false, batch_id: batch, reference_at: reference_at
    ).perform
    conv.reload
  end

  it 'previews in DRY_RUN and restores exact status, assignee, timestamps, and cleans metadata silently when applied' do
    old_ts = (reference_at - 20.days).change(usec: 0)
    conv = seed_cleaned_conversation(assignee: agent, old_ts: old_ts)
    clear_enqueued_jobs

    dry_result = described_class.new(account: account, batch_id: batch_id, dry_run: true).perform
    expect(dry_result).to have_attributes(dry_run: true, matched: 1, restored: 1, reassigned: 1, skipped_changed_after_cleanup: 0)
    expect(conv.reload.status).to eq('resolved')

    applied = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform
    expect(applied).to have_attributes(dry_run: false, matched: 1, restored: 1, reassigned: 1, skipped_changed_after_cleanup: 0)
    expect(enqueued_jobs).to be_empty
    expect(conv.reload).to have_attributes(
      status: 'open', assignee_id: agent.id, waiting_since: old_ts, status_changed_at: old_ts,
      additional_attributes: { 'umbler_historical_import' => true }
    )

    repeat = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform
    expect(repeat).to have_attributes(matched: 0, restored: 0)
  end

  it 'skips conversations manually reopened or that received new chat messages after cleanup' do
    reopened = seed_cleaned_conversation(assignee: agent)
    reopened.update_columns(status: Conversation.statuses.fetch('open')) # rubocop:disable Rails/SkipsModelValidations

    messaged = seed_cleaned_conversation(assignee: agent)
    cleaned_at = Time.iso8601(messaged.additional_attributes.dig('psr_backlog_cleanup', 'cleaned_at'))
    new_msg = create(:message, account: account, inbox: inbox, conversation: messaged,
                               sender: messaged.contact, message_type: :incoming, private: false, content: 'Oi novamente')
    new_msg.update_columns(created_at: cleaned_at + 5.seconds) # rubocop:disable Rails/SkipsModelValidations
    messaged.update_columns(status: Conversation.statuses.fetch('resolved')) # rubocop:disable Rails/SkipsModelValidations

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(matched: 2, restored: 0, reassigned: 0, skipped_changed_after_cleanup: 2)
    expect(reopened.reload.status).to eq('open')
    expect(messaged.reload.status).to eq('resolved')
  end

  it 'restores status safely without invalid assignee_id when previous agent is no longer in account' do
    removed_agent = create(:user, account: account, role: :agent)
    conv = seed_cleaned_conversation(assignee: removed_agent)
    AccountUser.where(account: account, user: removed_agent).delete_all

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(matched: 1, restored: 1, reassigned: 0)
    expect(conv.reload).to have_attributes(status: 'open', assignee_id: nil)
  end

  it 'scopes rollback strictly to the requested account and batch_id' do
    other_batch_conv = seed_cleaned_conversation(batch: 'psr-other-batch')

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(matched: 0, restored: 0)
    expect(other_batch_conv.reload.status).to eq('resolved')
  end
end
