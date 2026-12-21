require 'rails_helper'
require 'rake'

RSpec.describe Psr::RyzeJidBackfill do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).reload.inbox }

  def create_direct_conversation(source_id:, additional_attributes: {}, last_activity_at: Time.current, contact: nil, target_inbox: inbox)
    resolved_contact = contact || create(:contact, account: target_inbox.account)
    contact_inbox = target_inbox.contact_inboxes.find_by(contact: resolved_contact, source_id: source_id) ||
                    create(:contact_inbox, contact: resolved_contact, inbox: target_inbox, source_id: source_id)
    conversation = create(
      :conversation,
      account: target_inbox.account,
      inbox: target_inbox,
      contact: resolved_contact,
      contact_inbox: contact_inbox,
      additional_attributes: additional_attributes
    )
    # rubocop:disable Rails/SkipsModelValidations
    conversation.update_columns(last_activity_at: last_activity_at)
    # rubocop:enable Rails/SkipsModelValidations
    conversation.reload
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

  describe '#perform' do
    it 'performs zero database writes in dry_run mode and emits a PII-free summary' do
      conv = create_direct_conversation(source_id: '5511999991111')
      logs = []
      allow(Rails.logger).to receive(:info) { |line| logs << line }

      result = described_class.new(account: account, inbox: inbox).perform

      expect(result).to have_attributes(
        dry_run: true,
        account_id: account.id,
        inbox_id: inbox.id,
        inspected: 1,
        eligible: 1,
        updated: 0,
        skipped_existing_jid: 0,
        skipped_duplicate_contact: 0,
        skipped_invalid_source_id: 0,
        errors: 0
      )
      expect(conv.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(logs.last).to include('[DRY RUN]', "account_id=#{account.id}", "inbox_id=#{inbox.id}", 'eligible=1', 'updated=0')
      expect(logs.last).not_to include('5511999991111', '@s.whatsapp.net')
    end

    it 'binds unambiguous conversations, preserves existing attributes, keeps history binding unverified, and is idempotent' do
      conv = create_direct_conversation(
        source_id: '5511999992222',
        additional_attributes: { 'umbler_historical_import' => true }
      )
      other_inbox = create(:channel_api, account: account).reload.inbox
      untouched = create_direct_conversation(source_id: '5511999993333', target_inbox: other_inbox)

      with_modified_env(
        RYZE_DIRECT_INBOX_ENABLED: 'true',
        RYZE_INBOX_ID: inbox.id.to_s,
        RYZE_INSTANCE_NAME: 'psr-test',
        RYZE_HISTORY_BINDING_SECRET: 'test-only-secret'
      ) do
        first_run = described_class.new(account: account, inbox: inbox, dry_run: false).perform
        second_run = described_class.new(account: account, inbox: inbox, dry_run: false).perform

        expect(first_run).to have_attributes(dry_run: false, inspected: 1, eligible: 1, updated: 1, errors: 0)
        expect(second_run).to have_attributes(inspected: 0, eligible: 0, updated: 0, errors: 0)
        expect(conv.reload.additional_attributes).to eq(
          'umbler_historical_import' => true,
          'whatsapp_jid' => '5511999992222@s.whatsapp.net'
        )
        expect(Ryze::HistoryBinding.verified?(conv)).to be(false)
        expect(untouched.reload.additional_attributes['whatsapp_jid']).to be_nil
      end
    end

    it 'skips existing JIDs, older duplicate conversations of the same contact, and invalid or group source IDs' do
      taken_jid = '5511999994444@s.whatsapp.net'
      create_direct_conversation(source_id: 'legacy-owner', additional_attributes: { 'whatsapp_jid' => taken_jid })
      blocked = create_direct_conversation(source_id: '5511999994444')

      multi_contact = create(:contact, account: account)
      older = create_direct_conversation(source_id: '5511999995555', contact: multi_contact, last_activity_at: 2.days.ago)
      latest = create_direct_conversation(source_id: '5511999995555', contact: multi_contact, last_activity_at: 1.day.ago)

      group_conv = create_direct_conversation(source_id: '120363012345678901@g.us')
      short_conv = create_direct_conversation(source_id: '12345')

      result = described_class.new(account: account, inbox: inbox, dry_run: false, batch_size: 2).perform

      expect(result).to have_attributes(
        inspected: 5,
        eligible: 1,
        updated: 1,
        skipped_existing_jid: 1,
        skipped_duplicate_contact: 1,
        skipped_invalid_source_id: 2,
        errors: 0
      )
      expect(blocked.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(older.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(latest.reload.additional_attributes['whatsapp_jid']).to eq('5511999995555@s.whatsapp.net')
      expect(group_conv.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(short_conv.reload.additional_attributes['whatsapp_jid']).to be_nil
    end

    it 'respects max_conversations and validates scope and arguments' do
      create_direct_conversation(source_id: '5511999996661')
      create_direct_conversation(source_id: '5511999996662')

      result = described_class.new(account: account, inbox: inbox, dry_run: false, max_conversations: 1, batch_size: 1).perform
      expect(result).to have_attributes(inspected: 1, eligible: 1, updated: 1)

      other_account_inbox = create(:channel_api).reload.inbox
      non_api_inbox = create(:inbox, account: account)

      expect { described_class.new(account: account, inbox: other_account_inbox) }.to raise_error(ArgumentError, /belong/)
      expect { described_class.new(account: account, inbox: non_api_inbox) }.to raise_error(ArgumentError, /API inbox/)
      expect { described_class.new(account: account, inbox: inbox, dry_run: 'maybe') }.to raise_error(ArgumentError, /Invalid dry_run/)
    end

    it 'counts per-conversation persistence failures without halting the run' do
      failing = create_direct_conversation(source_id: '5511999997771')
      succeeding = create_direct_conversation(source_id: '5511999997772')
      allow(Rails.logger).to receive(:warn)

      service = described_class.new(account: account, inbox: inbox, dry_run: false)
      allow(service).to receive(:persist_jid).and_wrap_original do |original, conversation, jid|
        raise ActiveRecord::StatementInvalid, 'simulated error' if conversation.id == failing.id

        original.call(conversation, jid)
      end

      result = service.perform

      expect(result).to have_attributes(inspected: 2, eligible: 2, updated: 1, errors: 1)
      expect(succeeding.reload.additional_attributes['whatsapp_jid']).to eq('5511999997772@s.whatsapp.net')
      expect(Rails.logger).to have_received(:warn).with(/conversation_id=#{failing.id}/)
    end
  end

  describe 'rake task psr:backfill_whatsapp_jid' do
    before { Rake::Task['psr:backfill_whatsapp_jid'].reenable }

    it 'defaults to DRY_RUN=true and RYZE_INBOX_ID, and applies when DRY_RUN=false' do
      conv = create_direct_conversation(source_id: '5511999998888')

      dry_output = capture_stdout do
        with_modified_env(RYZE_INBOX_ID: inbox.id.to_s) do
          Rake::Task['psr:backfill_whatsapp_jid'].invoke(account.id.to_s)
        end
      end

      expect(dry_output).to include('[DRY RUN]', "account_id=#{account.id}", "inbox_id=#{inbox.id}", 'eligible=1', 'updated=0')
      expect(dry_output).not_to include('5511999998888')
      expect(conv.reload.additional_attributes['whatsapp_jid']).to be_nil

      Rake::Task['psr:backfill_whatsapp_jid'].reenable
      apply_output = capture_stdout do
        with_modified_env(DRY_RUN: 'false', MAX_CONVERSATIONS: '10', BATCH_SIZE: '5') do
          Rake::Task['psr:backfill_whatsapp_jid'].invoke(account.id.to_s, inbox.id.to_s)
        end
      end

      expect(apply_output).to include('[APPLIED]', 'eligible=1', 'updated=1')
      expect(conv.reload.additional_attributes['whatsapp_jid']).to eq('5511999998888@s.whatsapp.net')
    end
  end
end
