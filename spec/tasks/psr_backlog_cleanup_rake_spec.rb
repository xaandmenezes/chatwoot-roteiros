require 'rails_helper'
require 'rake'

RSpec.describe Psr::BacklogCleanup do
  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account) }
  let!(:inbox) { channel_api.reload.inbox }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let(:reference_at) { Time.iso8601('2026-12-16T18:00:00Z') }

  before do
    Rake::Task['psr:cleanup_backlog'].reenable
    Rake::Task['psr:rollback_backlog_cleanup'].reenable
  end

  def create_stale_conversation(age_days:, message_type: :outgoing, label: nil)
    ts = (reference_at - age_days.days).change(usec: 0)
    contact = create(:contact, account: account, name: 'Cliente Confidencial', phone_number: '+5573999887766')
    contact.update_labels([label]) if label
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox)
    conv = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                                 status: :open, assignee: agent)
    msg = create(:message, account: account, inbox: inbox, conversation: conv,
                           sender: message_type == :incoming ? contact : agent,
                           message_type: message_type, private: false, content: 'Mensagem teste')
    msg.update_columns(created_at: ts, updated_at: ts) # rubocop:disable Rails/SkipsModelValidations
    conv.update_columns(last_activity_at: ts, waiting_since: ts, status_changed_at: ts, updated_at: ts) # rubocop:disable Rails/SkipsModelValidations
    conv.reload
  end

  it 'defaults psr:cleanup_backlog to DRY_RUN=true and prints a PII-free report without mutating records' do
    stale = create_stale_conversation(age_days: 10, message_type: :incoming)
    create_stale_conversation(age_days: 20, message_type: :outgoing, label: 'dez2026')
    base_env = { BATCH_ID: 'rake-cleanup-dry', REFERENCE_AT: reference_at.iso8601 }

    dry_out = capture_stdout do
      with_modified_env(**base_env) { Rake::Task['psr:cleanup_backlog'].invoke(account.id.to_s, inbox.id.to_s) }
    end

    expect(dry_out).to include('[DRY RUN]', 'batch_id=rake-cleanup-dry', 'eligible=1', 'resolved=0', 'protected_label=1')
    expect(dry_out).not_to include('Cliente Confidencial', '+5573999887766')
    expect(stale.reload.status).to eq('open')
  end

  it 'applies cleanup with DRY_RUN=false and rolls back cleanly via psr:rollback_backlog_cleanup' do
    stale = create_stale_conversation(age_days: 10, message_type: :incoming)
    protected_conv = create_stale_conversation(age_days: 20, message_type: :outgoing, label: 'dez2026')
    env = { DRY_RUN: 'false', BATCH_ID: 'rake-cleanup-01', REFERENCE_AT: reference_at.iso8601 }

    apply_out = capture_stdout do
      with_modified_env(**env) { Rake::Task['psr:cleanup_backlog'].invoke(account.id.to_s, inbox.id.to_s) }
    end

    expect(apply_out).to include('[APPLIED]', 'resolved=1', 'unassigned=1', 'kept=1')
    expect(stale.reload).to have_attributes(status: 'resolved', assignee_id: nil)
    expect(protected_conv.reload.status).to eq('open')

    rb_out = capture_stdout do
      with_modified_env(DRY_RUN: 'false') { Rake::Task['psr:rollback_backlog_cleanup'].invoke(account.id.to_s, 'rake-cleanup-01') }
    end

    expect(rb_out).to include('[APPLIED]', 'matched=1', 'restored=1', 'reassigned=1')
    expect(stale.reload).to have_attributes(status: 'open', assignee_id: agent.id)
  end

  it 'supports disabling agent-last window and protected labels via ENV overrides' do
    conv = create_stale_conversation(age_days: 5, message_type: :outgoing, label: 'dez2026')
    env = {
      DRY_RUN: 'false', BATCH_ID: 'rake-cleanup-02', REFERENCE_AT: reference_at.iso8601,
      AGENT_LAST_OLDER_THAN_DAYS: 'off', PROTECT_LABELS: 'none'
    }

    output = capture_stdout do
      with_modified_env(**env) { Rake::Task['psr:cleanup_backlog'].invoke(account.id.to_s, inbox.id.to_s) }
    end

    expect(output).to include('agent_last_older_than_days=off', 'protected_labels=none', 'resolved=0', 'kept_recent=1')
    expect(conv.reload.status).to eq('open')
  end

  def capture_stdout
    original = $stdout
    buffer = StringIO.new
    $stdout = buffer
    yield
    buffer.string
  ensure
    $stdout = original
  end
end
