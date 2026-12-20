require 'rails_helper'
require 'rake'
require 'tmpdir'

RSpec.describe Psr::AttributionBackfill do
  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account) }
  let!(:inbox) { channel_api.reload.inbox }

  before do
    Rake::Task['psr:backfill_attributions'].reenable
    Rake::Task['psr:rollback_attributions'].reenable
  end

  def create_sample_conversation(created_at:, phone:, text:, labels: [])
    contact = create(:contact, account: account, name: 'Cliente Sigiloso', phone_number: phone)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox)
    conv = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    conv.update_labels(labels) if labels.any?
    msg = create(:message, account: account, inbox: inbox, conversation: conv, sender: contact,
                           message_type: :incoming, private: false, content: text)
    # rubocop:disable Rails/SkipsModelValidations
    msg.update_columns(created_at: created_at, updated_at: created_at)
    conv.update_columns(created_at: created_at, updated_at: created_at, last_activity_at: created_at)
    # rubocop:enable Rails/SkipsModelValidations
    conv.reload
  end

  it 'defaults to DRY_RUN=true, outputs PII-free summary, and prints resume_hint when capped' do
    c1 = create_sample_conversation(created_at: 5.days.ago.change(usec: 0), phone: '+5573999112233', text: 'vim pelo Site')
    create_sample_conversation(created_at: 4.days.ago.change(usec: 0), phone: '+5573999112234', text: 'Oi', labels: ['google-ads'])

    env = { ACCOUNT_ID: account.id.to_s, INBOX_ID: inbox.id.to_s, MAX_CONVERSATIONS: '1', ENRICH_REMOTE: 'false' }
    output = capture_stdout { with_modified_env(**env) { Rake::Task['psr:backfill_attributions'].invoke } }

    expect(output).to include(
      '[DRY RUN]', "account_id=#{account.id}", 'force_re_enrich=false', 'eligible=1',
      'capped=true', 'ENRICH_REMOTE=false', 'FORCE_RE_ENRICH=false', "CURSOR_ID=#{c1.id}"
    )
    expect(output).not_to include('Cliente Sigiloso', '+5573999112233', 'vim pelo Site')
    expect(c1.reload.psr_conversation_attribution).to be_nil
  end

  it 'omits rollback_hint on dry_run and includes SNAPSHOT_PATH in resume_hint when capped' do
    Dir.mktmpdir do |dir|
      snapshot_path = File.join(dir, 'dry.jsonl')
      create_sample_conversation(created_at: 5.days.ago.change(usec: 0), phone: '+5573999112238', text: 'vim pelo Site')
      create_sample_conversation(created_at: 4.days.ago.change(usec: 0), phone: '+5573999112239', text: 'vim pelo Instagram')

      env = {
        ACCOUNT_ID: account.id.to_s, MAX_CONVERSATIONS: '1', ENRICH_REMOTE: 'false',
        FORCE_RE_ENRICH: 'true', SNAPSHOT_PATH: snapshot_path
      }
      output = capture_stdout { with_modified_env(**env) { Rake::Task['psr:backfill_attributions'].invoke } }

      expect(output).to include(
        'force_re_enrich=true', "snapshot_path=#{snapshot_path}", 'snapshot_entries=0',
        "SNAPSHOT_PATH=#{snapshot_path}", 'FORCE_RE_ENRICH=true', 'ENRICH_REMOTE=false'
      )
      expect(output).not_to include('rollback_hint=')
    end
  end

  it 'applies attributions when DRY_RUN=false using positional rake arguments' do
    conv = create_sample_conversation(created_at: 3.days.ago.change(usec: 0), phone: '+5573999112235', text: 'vim pelo Instagram')

    output = capture_stdout do
      with_modified_env(DRY_RUN: 'false', ENRICH_REMOTE: 'false') do
        Rake::Task['psr:backfill_attributions'].invoke(account.id.to_s, '30', '10')
      end
    end

    expect(output).to include('[APPLIED]', 'created=1', 'attribution_rule=1')
    expect(conv.reload.psr_conversation_attribution).to have_attributes(
      resolution_method: 'attribution_rule', confidence: 85, utm_source: 'instagram'
    )
  end

  it 'records a snapshot during backfill and rolls back via psr:rollback_attributions' do
    Dir.mktmpdir do |dir|
      snapshot_path = File.join(dir, 'snap.jsonl')
      conv = create_sample_conversation(created_at: 3.days.ago.change(usec: 0), phone: '+5573999112236', text: 'vim pelo Site')

      apply_output = capture_stdout do
        with_modified_env(DRY_RUN: 'false', ENRICH_REMOTE: 'false', SNAPSHOT_PATH: snapshot_path) do
          Rake::Task['psr:backfill_attributions'].invoke(account.id.to_s, '30', '10')
        end
      end

      expect(apply_output).to include("snapshot_path=#{snapshot_path}", 'snapshot_entries=1', 'rollback_hint=')
      expect(conv.reload.psr_conversation_attribution).to be_present

      rollback_output = capture_stdout do
        with_modified_env(DRY_RUN: 'false') do
          Rake::Task['psr:rollback_attributions'].invoke(account.id.to_s, snapshot_path)
        end
      end

      expect(rollback_output).to include('[ROLLED BACK]', 'deleted=1', 'errors=0')
      expect(conv.reload.psr_conversation_attribution).to be_nil
    end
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
