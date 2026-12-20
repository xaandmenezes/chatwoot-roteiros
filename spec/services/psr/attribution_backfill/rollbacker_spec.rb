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
      expect(conv_existing.reload.psr_conversation_attribution.origin_label).to eq('Google Ads')
      expect(conv_new.reload.psr_conversation_attribution.origin_label).to eq('Site')

      dry_rollback = described_class.new(account: account, snapshot_path: snapshot_path, dry_run: true).perform
      expect(dry_rollback).to have_attributes(entries: 2, would_restore: 1, would_delete: 1, restored: 0, deleted: 0)
      expect(conv_existing.reload.psr_conversation_attribution.origin_label).to eq('Google Ads')

      applied_rollback = described_class.new(account: account, snapshot_path: snapshot_path, dry_run: false).perform
      expect(applied_rollback).to have_attributes(entries: 2, restored: 1, deleted: 1, errors: 0)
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
end
