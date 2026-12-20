require 'rails_helper'
require 'tmpdir'

RSpec.describe Psr::AttributionBackfill::Rollbacker do
  let(:account) { create(:account) }
  let(:channel_api) { create(:channel_api, account: account) }
  let(:inbox) { channel_api.reload.inbox }
  let(:track_client) { instance_double(Psr::TrackClient, enabled?: true) }

  def create_conv_with_message(created_at:, text:)
    contact = create(:contact, account: account)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox)
    conv = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    msg = create(:message, account: account, inbox: inbox, conversation: conv, sender: contact,
                           message_type: :incoming, private: false, content: text)
    # rubocop:disable Rails/SkipsModelValidations
    msg.update_columns(created_at: created_at, updated_at: created_at)
    conv.update_columns(created_at: created_at, updated_at: created_at, last_activity_at: created_at)
    # rubocop:enable Rails/SkipsModelValidations
    conv.reload
  end

  it 'snapshots backfill mutations and rolls back created and updated attributions cleanly' do
    Dir.mktmpdir do |dir|
      snapshot_path = File.join(dir, 'backfill_snapshot.jsonl')
      t_existing = 5.days.ago.change(usec: 0)
      t_new = 4.days.ago.change(usec: 0)

      conv_existing = create_conv_with_message(created_at: t_existing, text: 'Oi (ref: GADS01)')
      Psr::ConversationAttribution.create!(
        conversation: conv_existing,
        resolution_method: 'ref_code',
        confidence: 99,
        origin_channel: 'tracked_link',
        origin_label: 'Link rastreado',
        ref_code: 'GADS01',
        message_at: t_existing,
        evidence: { 'layer' => 'ref_code', 'ref_code' => 'GADS01', 'track_psr_checked' => true }
      )
      conv_new = create_conv_with_message(created_at: t_new, text: 'vim pelo Site')

      allow(track_client).to receive(:ref_code).with('GADS01').and_return(
        'found' => true,
        'resolved_origin' => 'Google Ads',
        'utm_source' => 'site',
        'utm_medium' => 'website',
        'gclid' => 'gclid-1',
        'route' => { 'id' => 2, 'name' => 'Site PSR', 'slug' => 'sitepsr' },
        'clicked_at' => (t_existing - 20.seconds).iso8601
      )

      run_result = Psr::AttributionBackfill::Runner.new(
        account: account,
        client: track_client,
        dry_run: false,
        days_back: 30,
        force_re_enrich: true,
        snapshot_path: snapshot_path
      ).perform

      expect(run_result).to have_attributes(created: 1, updated: 1, snapshot_entries: 2)
      applied_labels = [conv_existing, conv_new].map { |conv| conv.reload.psr_conversation_attribution.origin_label }
      expect(applied_labels).to eq(['Google Ads', 'Site'])

      dry_rollback = described_class.new(account: account, snapshot_path: snapshot_path, dry_run: true).perform
      expect(dry_rollback).to have_attributes(entries_count: 2, would_restore: 1, would_delete: 1, restored: 0, deleted: 0)

      applied_rollback = described_class.new(account: account, snapshot_path: snapshot_path, dry_run: false).perform
      expect(applied_rollback).to have_attributes(entries_count: 2, restored: 1, deleted: 1, errors: 0)
      expect(conv_existing.reload.psr_conversation_attribution).to have_attributes(
        origin_label: 'Link rastreado',
        route_name: nil,
        utm_source: nil
      )
      expect(conv_new.reload.psr_conversation_attribution).to be_nil
    end
  end

  it 'rejects snapshot files belonging to another account' do
    other_account = create(:account)
    Dir.mktmpdir do |dir|
      snapshot_path = File.join(dir, 'foreign.jsonl')
      File.write(snapshot_path, JSON.generate('account_id' => other_account.id, 'conversation_id' => 1, 'action' => 'created'))

      expect do
        described_class.new(account: account, snapshot_path: snapshot_path, dry_run: true).perform
      end.to raise_error(ArgumentError, /belongs to account_id=#{other_account.id}/)
    end
  end

  it 'does not write snapshot entries for preserved or failed mutations' do
    Dir.mktmpdir do |dir|
      snapshot_path = File.join(dir, 'atomic.jsonl')
      conv_preserved = create_conv_with_message(created_at: 5.days.ago.change(usec: 0), text: 'vim pelo Site')
      Psr::ConversationAttribution.create!(
        conversation: conv_preserved, resolution_method: 'ref_code', confidence: 99,
        origin_channel: 'tracked_link', origin_label: 'Google Ads', ref_code: 'KEEP1',
        evidence: { 'layer' => 'ref_code', 'track_psr_checked' => true, 'ref_code_verified' => true }
      )
      conv_failing = create_conv_with_message(created_at: 4.days.ago.change(usec: 0), text: 'vim pelo Instagram')
      allow(conv_failing).to receive(:create_psr_conversation_attribution!).and_raise(ActiveRecord::RecordInvalid)

      store = Psr::AttributionBackfill::SnapshotStore.new(path: snapshot_path, enabled: true)
      config = Psr::AttributionBackfill::Config.build(dry_run: false, enrich_remote: false, snapshot_path: snapshot_path)
      applier = Psr::AttributionBackfill::Applier.new(
        config: config,
        remote_enricher: Psr::AttributionBackfill::RemoteEnricher.new(config: config, client: track_client),
        snapshot_store: store
      )
      candidate = Psr::AttributionBackfill::CandidateResolver::Candidate.new(
        resolution_method: 'attribution_rule', confidence: 85,
        attributes: { origin_channel: 'site', origin_label: 'Site' }, remote_payload: nil
      )
      metadata = Psr::AttributionBackfill::CandidateResolver::Metadata.new(passeio: nil, travel_month: nil)

      preserved_outcome = applier.call(
        conversation: conv_preserved, existing: conv_preserved.psr_conversation_attribution,
        candidate: candidate, metadata: metadata
      )
      expect(preserved_outcome.action).to eq(:preserved)
      expect do
        applier.call(conversation: conv_failing, existing: nil, candidate: candidate, metadata: metadata)
      end.to raise_error(ActiveRecord::RecordInvalid)
      expect(store.recorded_count).to eq(0)
      expect(File.exist?(snapshot_path)).to be(false)
    end
  end

  it 'rejects appending to an existing snapshot file from another account' do
    other_account = create(:account)
    conv = create_conv_with_message(created_at: 3.days.ago.change(usec: 0), text: 'vim pelo Site')

    Dir.mktmpdir do |dir|
      snapshot_path = File.join(dir, 'mixed.jsonl')
      File.write(snapshot_path, "#{JSON.generate('account_id' => other_account.id, 'conversation_id' => 1, 'action' => 'created')}\n")
      store = Psr::AttributionBackfill::SnapshotStore.new(path: snapshot_path, enabled: true)

      expect do
        store.record_before_mutation(conversation: conv, existing: nil)
      end.to raise_error(ArgumentError, /belongs to account_id=#{other_account.id}/)
    end
  end

  it 'strictly validates account_id, conversation_id, and action and counts concurrent deletes as skipped' do
    conv = create_conv_with_message(created_at: 3.days.ago.change(usec: 0), text: 'vim pelo Site')
    Psr::ConversationAttribution.create!(
      conversation: conv, resolution_method: 'attribution_rule', confidence: 85, origin_label: 'Site'
    )

    Dir.mktmpdir do |dir|
      bad_account = File.join(dir, 'bad_account.jsonl')
      File.write(bad_account, JSON.generate('account_id' => "#{account.id}abc", 'conversation_id' => conv.id, 'action' => 'created'))
      expect { described_class.new(account: account, snapshot_path: bad_account, dry_run: true).perform }
        .to raise_error(ArgumentError, /belongs to account_id=/)

      bad_conv = File.join(dir, 'bad_conv.jsonl')
      File.write(bad_conv, JSON.generate('account_id' => account.id, 'conversation_id' => 0, 'action' => 'created'))
      expect { described_class.new(account: account, snapshot_path: bad_conv, dry_run: true).perform }
        .to raise_error(ArgumentError, /invalid conversation_id/)

      bad_action = File.join(dir, 'bad_action.jsonl')
      File.write(bad_action, JSON.generate('account_id' => account.id, 'conversation_id' => conv.id, 'action' => 'deleted'))
      expect { described_class.new(account: account, snapshot_path: bad_action, dry_run: true).perform }
        .to raise_error(ArgumentError, /invalid action/)

      race_path = File.join(dir, 'race.jsonl')
      File.write(race_path, JSON.generate('account_id' => account.id, 'conversation_id' => conv.id, 'action' => 'created'))
      conversations_scope = account.conversations
      allow(account).to receive(:conversations).and_return(conversations_scope)
      allow(conversations_scope).to receive(:find_by).with(id: conv.id).and_return(conv)
      allow(conv).to receive(:reload_psr_conversation_attribution).and_return(nil)

      race_result = described_class.new(account: account, snapshot_path: race_path, dry_run: false).perform
      expect(race_result).to have_attributes(deleted: 0, skipped: 1, errors: 0)
    end
  end
end
