require 'rails_helper'
require 'rake'

RSpec.describe Psr::RyzeJidBackfill do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).reload.inbox }

  def create_direct_conversation(source_id:, additional_attributes: {}, last_activity_at: Time.current, contact: nil, **options)
    target_inbox = options.fetch(:target_inbox, inbox)
    status = options.fetch(:status, :open)
    resolved_contact = contact || create(:contact, account: target_inbox.account)
    contact_inbox = target_inbox.contact_inboxes.find_by(contact: resolved_contact, source_id: source_id) ||
                    create(:contact_inbox, contact: resolved_contact, inbox: target_inbox, source_id: source_id)
    conversation = create(
      :conversation,
      account: target_inbox.account,
      inbox: target_inbox,
      contact: resolved_contact,
      contact_inbox: contact_inbox,
      status: status,
      additional_attributes: additional_attributes
    )
    conversation.update!(last_activity_at: last_activity_at)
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
        dry_run: true, account_id: account.id, inbox_id: inbox.id, inspected: 1, eligible: 1, updated: 0,
        skipped_existing_jid: 0, skipped_duplicate_contact: 0, skipped_invalid_source_id: 0,
        skipped_unverified_source_id: 0, errors: 0
      )
      expect(conv.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(logs.last).to include('[DRY RUN]', "account_id=#{account.id}", "inbox_id=#{inbox.id}", 'eligible=1', 'updated=0')
      expect(logs.last).not_to include('5511999991111', '@s.whatsapp.net')
    end

    it 'accepts canonical @s.whatsapp.net and @lid source_ids, skips callbacks and updated_at churn, and is idempotent' do
      bare_conv = create_direct_conversation(source_id: '5511999992222', additional_attributes: { 'referral' => 'meta' })
      canonical_conv = create_direct_conversation(source_id: '5573999112233@s.whatsapp.net')
      lid_conv = create_direct_conversation(source_id: '100200300400500@lid')
      original_updated_at = bare_conv.updated_at
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      with_modified_env(
        RYZE_DIRECT_INBOX_ENABLED: 'true', RYZE_GROUPS_INBOX_ENABLED: 'true',
        RYZE_INBOX_ID: inbox.id.to_s, RYZE_INSTANCE_NAME: 'psr-test', RYZE_HISTORY_BINDING_SECRET: 'test-only-secret'
      ) do
        first_run = described_class.new(account: account, inbox: inbox, dry_run: false).perform
        second_run = described_class.new(account: account, inbox: inbox, dry_run: false).perform

        expect(first_run).to have_attributes(dry_run: false, inspected: 3, eligible: 3, updated: 3, errors: 0)
        expect(second_run).to have_attributes(inspected: 0, eligible: 0, updated: 0, errors: 0)
        expect(bare_conv.reload).to have_attributes(
          additional_attributes: { 'referral' => 'meta', 'whatsapp_jid' => '5511999992222@s.whatsapp.net' },
          updated_at: original_updated_at
        )
        expect([canonical_conv.reload.additional_attributes['whatsapp_jid'], lid_conv.reload.additional_attributes['whatsapp_jid']]).to eq(
          ['5573999112233@s.whatsapp.net', '100200300400500@lid']
        )
        expect(Ryze::HistoryBinding.verified?(bare_conv)).to be(false)
      end
      expect(Rails.configuration.dispatcher).not_to have_received(:dispatch)
    end

    it 'skips Umbler imports and unverified 13-digit BR mobiles outside DDD 11-28 as unverified' do
      umbler_conv = create_direct_conversation(source_id: '5511999993331', additional_attributes: { 'umbler_chat_id' => 'umb-1' })
      umbler_contact = create(:contact, account: account, additional_attributes: { 'umbler_import_batch_id' => 'batch-1' })
      umbler_contact_conv = create_direct_conversation(source_id: '5511999993332', contact: umbler_contact)
      ddd73_mobile = create_direct_conversation(source_id: '5573999112233')
      ddd73_eight_digit = create_direct_conversation(source_id: '557399112233')

      result = described_class.new(account: account, inbox: inbox, dry_run: false).perform

      expect(result).to have_attributes(inspected: 4, eligible: 1, updated: 1, skipped_unverified_source_id: 3, errors: 0)
      expect(umbler_conv.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(umbler_contact_conv.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(ddd73_mobile.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(ddd73_eight_digit.reload.additional_attributes['whatsapp_jid']).to eq('557399112233@s.whatsapp.net')
    end

    it 'prevents existing JID, BR variant, same-contact @lid split-brain, and elects open over resolved' do
      create_direct_conversation(source_id: 'legacy-owner', additional_attributes: { 'whatsapp_jid' => '551199994444@s.whatsapp.net' })
      variant_blocked = create_direct_conversation(source_id: '5511999994444')

      lid_contact = create(:contact, account: account)
      create_direct_conversation(source_id: 'legacy-lid', contact: lid_contact, additional_attributes: { 'whatsapp_jid' => '200300400500@lid' })
      split_blocked = create_direct_conversation(source_id: '5511999995550', contact: lid_contact)

      multi_contact = create(:contact, account: account)
      newer_resolved = create_direct_conversation(
        source_id: '5511999995555', contact: multi_contact, status: :resolved, last_activity_at: 1.hour.ago
      )
      older_open = create_direct_conversation(
        source_id: '5511999995555', contact: multi_contact, status: :open, last_activity_at: 2.days.ago
      )
      create_direct_conversation(source_id: '120363012345678901@g.us')
      create_direct_conversation(source_id: '12345')

      result = described_class.new(account: account, inbox: inbox, dry_run: false, batch_size: 2).perform

      expect(result).to have_attributes(
        inspected: 6, eligible: 1, updated: 1,
        skipped_existing_jid: 2, skipped_duplicate_contact: 1, skipped_invalid_source_id: 2, errors: 0
      )
      expect(variant_blocked.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(split_blocked.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(newer_resolved.reload.additional_attributes['whatsapp_jid']).to be_nil
      expect(older_open.reload.additional_attributes['whatsapp_jid']).to eq('5511999995555@s.whatsapp.net')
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
      allow(service).to receive(:persist_jid).and_wrap_original do |original, conversation, jid, conflict_jids|
        raise ActiveRecord::StatementInvalid, 'simulated error' if conversation.id == failing.id

        original.call(conversation, jid, conflict_jids)
      end

      result = service.perform

      expect(result).to have_attributes(inspected: 2, eligible: 2, updated: 1, errors: 1)
      expect(succeeding.reload.additional_attributes['whatsapp_jid']).to eq('5511999997772@s.whatsapp.net')
      expect(Rails.logger).to have_received(:warn).with(/conversation_id=#{failing.id}/)
    end

    it 'builds partial-index-compatible IN predicates with explicit non-null and non-empty guards' do
      sql = Ryze::WhatsappJid.in_condition(['5511999999999@s.whatsapp.net']).to_sql

      expect(sql).to include('IS NOT NULL')
      expect(sql).to match(/(!=|<>)\s*''/)
      expect(sql).to include("IN ('5511999999999@s.whatsapp.net')")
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
