require 'rails_helper'

RSpec.describe Psr::BacklogCleanup::Runner do
  let!(:account) { create(:account, settings: { 'reporting_timezone' => 'America/Sao_Paulo' }) }
  let!(:channel_api) { create(:channel_api, account: account, webhook_url: 'https://ryze-bridge.example.test/wh') }
  let!(:inbox) { channel_api.reload.inbox }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let(:reference_at) { Time.iso8601('2026-12-16T18:00:00Z') }
  let(:batch_id) { 'psr-backlog-spec-01' }

  def create_chat_conversation(last_msg_at:, last_msg_type: :outgoing, **opts)
    contact = create(:contact, account: account, custom_attributes: opts.fetch(:contact_attrs, {}))
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox)
    conversation = build_open_conversation(contact, contact_inbox, last_msg_at, opts)
    seed_chat_message(conversation, contact, last_msg_at, last_msg_type) if last_msg_at && last_msg_type
    apply_labels_and_timestamps(conversation, contact, last_msg_at, opts)
    conversation.reload
  end

  def build_open_conversation(contact, contact_inbox, last_msg_at, opts)
    create(
      :conversation,
      account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
      status: :open, last_activity_at: last_msg_at, waiting_since: last_msg_at,
      status_changed_at: last_msg_at, additional_attributes: opts.fetch(:conv_attrs, {}),
      **opts.fetch(:extra_conv_attrs, {})
    )
  end

  def seed_chat_message(conversation, contact, last_msg_at, last_msg_type)
    sender = last_msg_type == :incoming ? contact : agent
    msg = create(:message, account: account, inbox: inbox, conversation: conversation,
                           sender: sender, message_type: last_msg_type, private: false, content: 'Oi')
    msg.update_columns(created_at: last_msg_at, updated_at: last_msg_at) # rubocop:disable Rails/SkipsModelValidations
  end

  def apply_labels_and_timestamps(conversation, contact, last_msg_at, opts)
    contact.update_labels(opts[:contact_labels]) if Array(opts[:contact_labels]).any?
    conversation.update_labels(opts[:conv_labels]) if Array(opts[:conv_labels]).any?
    return unless last_msg_at

    conversation.update_columns(last_activity_at: last_msg_at, updated_at: last_msg_at) # rubocop:disable Rails/SkipsModelValidations
  end

  describe 'dry run and deterministic Go-Live Limpo classification' do
    it 'classifies stale, agent-last, recent, and awaiting-reply conversations accurately without mutating in DRY_RUN' do
      stale_in = create_chat_conversation(last_msg_at: reference_at - 10.days, last_msg_type: :incoming,
                                          extra_conv_attrs: { assignee: agent })
      agent_last = create_chat_conversation(last_msg_at: reference_at - 5.days, last_msg_type: :outgoing)
      awaiting_reply = create_chat_conversation(last_msg_at: reference_at - 5.days, last_msg_type: :incoming)
      recent = create_chat_conversation(last_msg_at: reference_at - 2.days, last_msg_type: :outgoing)

      allow(Psr::BacklogCleanup::CacheInvalidator).to receive(:invalidate!)
      result = described_class.new(
        account: account, inbox: inbox, dry_run: true, batch_id: batch_id, reference_at: reference_at
      ).perform

      expect(result).to have_attributes(
        dry_run: true, inspected: 4, eligible: 2, resolved: 0, unassigned: 1, kept: 2,
        skipped_changed_concurrently: 0,
        reason_counts: {
          'agent_last_stale' => 1, 'kept_awaiting_agent_reply' => 1,
          'kept_recent' => 1, 'stale_inactive' => 1
        }
      )
      expect(result.sample_resolved_display_ids).to contain_exactly(stale_in.display_id, agent_last.display_id)
      expect([stale_in, agent_last, awaiting_reply, recent].map { |c| c.reload.status }).to all(eq('open'))
      expect(stale_in.reload.assignee_id).to eq(agent.id)
      expect(Psr::BacklogCleanup::CacheInvalidator).not_to have_received(:invalidate!)
    end

    it 'ignores private notes, activity messages, handles zero-message fallback, and tie-breaks equal timestamps by id desc' do
      note_conv = create_chat_conversation(last_msg_at: reference_at - 5.days, last_msg_type: :outgoing)
      private_note = create(:message, account: account, inbox: inbox, conversation: note_conv,
                                      sender: agent, message_type: :outgoing, private: true, content: 'Nota interna')
      private_note.update_columns(created_at: reference_at - 1.hour) # rubocop:disable Rails/SkipsModelValidations
      activity = create(:message, account: account, inbox: inbox, conversation: note_conv,
                                  message_type: :activity, content: 'Atribuída')
      activity.update_columns(created_at: reference_at - 30.minutes) # rubocop:disable Rails/SkipsModelValidations

      no_msg_conv = create_chat_conversation(last_msg_at: reference_at - 10.days, last_msg_type: nil)

      tie_ts = (reference_at - 5.days).change(usec: 0)
      tie_conv = create_chat_conversation(last_msg_at: tie_ts, last_msg_type: :outgoing)
      later_in = create(:message, account: account, inbox: inbox, conversation: tie_conv,
                                  sender: tie_conv.contact, message_type: :incoming, private: false, content: 'Dúvida')
      later_in.update_columns(created_at: tie_ts, updated_at: tie_ts) # rubocop:disable Rails/SkipsModelValidations

      result = described_class.new(
        account: account, inbox: inbox, dry_run: false, batch_id: batch_id, reference_at: reference_at
      ).perform

      expect(result).to have_attributes(
        inspected: 3, resolved: 2, kept: 1,
        reason_counts: { 'agent_last_stale' => 1, 'kept_awaiting_agent_reply' => 1, 'stale_inactive' => 1 }
      )
      expect([note_conv.reload.status, no_msg_conv.reload.status]).to all(eq('resolved'))
      expect(tie_conv.reload.status).to eq('open')
    end
  end

  describe 'mandatory protections' do
    it 'never resolves groups, funnel stages, Viari links/labels, future travel dates, or protected labels' do
      stage = Psr::FunnelStage.create!(account: account, name: 'Negociação', slug: 'negociacao', role: 'open_quote', position: 0)
      old_ts = reference_at - 45.days
      # 2026-12-17T01:00:00Z is still 2026-12-16 22:00 in America/Sao_Paulo.
      tz_reference = Time.iso8601('2026-12-17T01:00:00Z')

      group_conv = create_chat_conversation(last_msg_at: old_ts, conv_attrs: { 'whatsapp_jid' => '12036300001@g.us' })
      stage_conv = create_chat_conversation(last_msg_at: old_ts, extra_conv_attrs: { psr_funnel_stage: stage })
      viari_link_conv = create_chat_conversation(last_msg_at: old_ts)
      Viari::ContactLink.create!(contact: viari_link_conv.contact, integration_scope: 'default', customer_id: SecureRandom.uuid)
      viari_lbl_conv = create_chat_conversation(last_msg_at: old_ts, contact_labels: ['viari-pos-d2'])
      future_trip_conv = create_chat_conversation(last_msg_at: old_ts, contact_attrs: { 'data_de_chegada' => '2026-12-16' })
      protected_lbl_conv = create_chat_conversation(last_msg_at: old_ts, contact_labels: ['dez2026'])
      past_trip_conv = create_chat_conversation(last_msg_at: old_ts, contact_attrs: { 'fim_da_viagem' => '2026-12-15' })

      result = described_class.new(
        account: account, inbox: inbox, dry_run: false, batch_id: batch_id, reference_at: tz_reference
      ).perform

      expect(result).to have_attributes(
        inspected: 7, eligible: 1, resolved: 1, kept: 6, reference_date: Date.new(2026, 12, 16),
        reason_counts: {
          'protected_funnel_stage' => 1, 'protected_future_travel_date' => 1, 'protected_group' => 1,
          'protected_label' => 1, 'protected_viari' => 2, 'stale_inactive' => 1
        }
      )
      protected_convs = [group_conv, stage_conv, viari_link_conv, viari_lbl_conv, future_trip_conv, protected_lbl_conv]
      expect(protected_convs.map { |conv| conv.reload.status }).to all(eq('open'))
      expect(past_trip_conv.reload.status).to eq('resolved')
    end
  end

  describe 'silent persistence, cache invalidation, pagination, and safety guards' do
    it 'resolves silently with zero jobs or reporting events, invalidates unread caches, and preserves timestamps/attrs' do
      old_ts = (reference_at - 20.days).change(usec: 0)
      conv = create_chat_conversation(
        last_msg_at: old_ts, last_msg_type: :outgoing,
        conv_attrs: { 'umbler_historical_import' => true, 'umbler_imported_chat_ids' => ['chat-1'] },
        extra_conv_attrs: { assignee: agent }
      )
      other_inbox = create(:channel_api, account: account).reload.inbox
      other_conv = create(:conversation, account: account, inbox: other_inbox, status: :open, last_activity_at: old_ts)
      allow(Psr::BacklogCleanup::CacheInvalidator).to receive(:invalidate!)
      clear_enqueued_jobs

      result = nil
      expect do
        result = described_class.new(
          account: account, inbox: inbox, dry_run: false, batch_id: batch_id, reference_at: reference_at
        ).perform
      end.not_to change(ReportingEvent, :count)

      expect(enqueued_jobs).to be_empty
      expect(Psr::BacklogCleanup::CacheInvalidator).to have_received(:invalidate!).with(account).once
      expect(result).to have_attributes(resolved: 1, unassigned: 1, sample_resolved_display_ids: [conv.display_id])
      expect(conv.reload).to have_attributes(
        status: 'resolved', assignee_id: nil, waiting_since: nil,
        last_activity_at: old_ts, updated_at: old_ts, status_changed_at: old_ts
      )
      expect(conv.additional_attributes).to include(
        'umbler_historical_import' => true, 'umbler_imported_chat_ids' => ['chat-1'],
        'psr_backlog_cleanup_batch_id' => batch_id,
        'psr_backlog_cleanup' => a_hash_including(
          'batch_id' => batch_id, 'reason' => 'stale_inactive', 'unassigned' => true,
          'previous_status' => 'open', 'previous_assignee_id' => agent.id
        )
      )
      expect(other_conv.reload.status).to eq('open')
    end

    it 'paginates cleanly across multiple chunks without skipping records, respects LIMIT, and is idempotent' do
      old_ts = reference_at - 15.days
      convs = Array.new(5) { create_chat_conversation(last_msg_at: old_ts, extra_conv_attrs: { assignee: agent }) }

      first = described_class.new(
        account: account, inbox: inbox, dry_run: false, batch_id: batch_id,
        reference_at: reference_at, unassign: false, limit: 3, chunk_size: 2
      ).perform

      expect(first).to have_attributes(eligible: 3, resolved: 3, unassigned: 0)
      expect(convs.first(3).map { |c| c.reload.assignee_id }).to all(eq(agent.id))

      second = described_class.new(
        account: account, inbox: inbox, dry_run: false, batch_id: 'psr-backlog-spec-02',
        reference_at: reference_at, chunk_size: 2
      ).perform
      third = described_class.new(
        account: account, inbox: inbox, dry_run: false, batch_id: 'psr-backlog-spec-03',
        reference_at: reference_at, chunk_size: 2
      ).perform

      expect(second).to have_attributes(inspected: 2, resolved: 2, unassigned: 2)
      expect(third).to have_attributes(inspected: 0, eligible: 0, resolved: 0)
      expect(convs.map { |c| c.reload.status }).to all(eq('resolved'))
    end

    it 'skips conversations concurrently modified before lock and excludes them from sample_resolved_display_ids' do
      old_ts = reference_at - 12.days
      messaged_conv = create_chat_conversation(last_msg_at: old_ts, last_msg_type: :outgoing)
      labeled_conv = create_chat_conversation(last_msg_at: old_ts, last_msg_type: :outgoing)
      assigned_conv = create_chat_conversation(last_msg_at: old_ts, last_msg_type: :outgoing)

      allow(Psr::BacklogCleanup::BatchApplier).to receive(:new).and_wrap_original do |orig, **kwargs|
        applier = orig.call(**kwargs)
        allow(applier).to receive(:lock_conversations).and_wrap_original do |lock_orig, ids|
          fresh = create(:message, account: account, inbox: inbox, conversation: messaged_conv,
                                   sender: messaged_conv.contact, message_type: :incoming, private: false, content: 'Voltei!')
          fresh.update_columns(created_at: reference_at - 1.minute) # rubocop:disable Rails/SkipsModelValidations
          labeled_conv.update_columns(cached_label_list: 'dez2026') # rubocop:disable Rails/SkipsModelValidations
          assigned_conv.update_columns(assignee_id: agent.id) # rubocop:disable Rails/SkipsModelValidations
          lock_orig.call(ids)
        end
        applier
      end

      result = described_class.new(
        account: account, inbox: inbox, dry_run: false, batch_id: batch_id, reference_at: reference_at
      ).perform

      expect(result).to have_attributes(eligible: 3, resolved: 0, skipped_changed_concurrently: 3, sample_resolved_display_ids: [])
      expect([messaged_conv, labeled_conv, assigned_conv].map { |c| c.reload.status }).to all(eq('open'))
    end
  end

  describe 'option validation' do
    it 'rejects invalid windows, booleans, chunk_size, batch_id, or mismatched inbox' do
      other_inbox = create(:channel_api, account: create(:account)).reload.inbox

      expect { described_class.new(account: account, inbox: other_inbox).perform }
        .to raise_error(ArgumentError, /inbox does not belong to account/)
      expect { described_class.new(account: account, inbox: inbox, older_than_days: 0).perform }
        .to raise_error(ArgumentError, /older_than_days must be positive/)
      expect { described_class.new(account: account, inbox: inbox, older_than_days: 3, agent_last_older_than_days: 5).perform }
        .to raise_error(ArgumentError, /agent_last_older_than_days must be <= older_than_days/)
      expect { described_class.new(account: account, inbox: inbox, unassign: 'flase').perform }
        .to raise_error(ArgumentError, /Invalid unassign/)
      expect { described_class.new(account: account, inbox: inbox, chunk_size: 1_001).perform }
        .to raise_error(ArgumentError, /chunk_size must be between 1 and 1000/)
      expect { described_class.new(account: account, inbox: inbox, batch_id: 'bad batch/id').perform }
        .to raise_error(ArgumentError, /Invalid batch_id/)
    end

    it 'accepts Ruby false to disable agent_last_older_than_days and protected_labels' do
      config = Psr::BacklogCleanup::Config.build(agent_last_older_than_days: false, protected_labels: false, unassign: 'no')

      expect(config).to include(agent_last_older_than_days: nil, protected_labels: [], unassign: false)
    end
  end
end
