require 'rails_helper'

RSpec.describe Ryze::ApplyAdOriginJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:attribution) { { 'origin_channel' => 'meta_ads', 'origin_source' => 'instagram', 'ad_id' => 'ad-10' } }
  let(:referral) { { 'source_url' => 'https://instagram.com/p/ad-10', 'source_type' => 'ad' } }

  after { Redis::Alfred.delete("PSR_ATTRIBUTION_DEFS:#{account.id}:v1") }

  it 'exits immediately with zero DB queries when PSR_ATTRIBUTION_ENABLED is not true' do
    allow(Inbox).to receive(:find_by)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      described_class.perform_now(inbox.id, [jid], 'msg-1', attribution, referral)
    end

    expect(Inbox).not_to have_received(:find_by)
  end

  it 'raises RetryableLookupError when conversation and contact do not exist yet' do
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        described_class.new.perform(inbox.id, [jid], 'missing-msg', attribution, referral)
      end.to raise_error(Ryze::ApplyAdOriginJob::RetryableLookupError)
    end
  end

  it 'raises RetryableLookupError when contact exists without a conversation yet' do
    contact = create(:contact, account: account)
    create(:contact_inbox, contact: contact, inbox: inbox, source_id: jid)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        described_class.new.perform(inbox.id, [jid], 'missing-msg', attribution, referral)
      end.to raise_error(Ryze::ApplyAdOriginJob::RetryableLookupError)
    end

    expect(contact.reload.custom_attributes).to be_blank
  end

  it 'configures retry_on for RetryableLookupError with backoff on default queue' do
    expect(described_class.queue_name).to eq('default')

    freeze_time do
      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        expect do
          described_class.perform_now(inbox.id, [jid], 'missing-msg', attribution, referral)
        end.to have_enqueued_job(described_class).on_queue('default')

        expect(enqueued_jobs.last[:at]).to be_between(1.second.from_now.to_f, 3.seconds.from_now.to_f)
      end
    end
  end

  it 'enqueues the ad enrichment job once attribution succeeds' do
    conversation = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid })
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, source_id: 'msg-1')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        described_class.perform_now(inbox.id, [jid], 'msg-1', attribution, referral)
      end.to have_enqueued_job(Ryze::EnrichAdOriginJob).with(conversation.contact.id, conversation.id, attribution).on_queue('default')
    end
  end

  it 'attributes contact, conversation, and message once resolved' do
    conversation = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid })
    message = create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, source_id: 'msg-1')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(inbox.id, [jid], 'msg-1', attribution, referral)
    end

    expect(conversation.contact.reload.custom_attributes['lead_origin_channel']).to eq('meta_ads')
    expect(conversation.reload.additional_attributes['referral']).to eq(referral)
    expect(message.reload.content_attributes['referral']).to eq(referral)
    expect(conversation.psr_conversation_attribution).to have_attributes(
      resolution_method: 'ad_payload',
      confidence: 95,
      origin_channel: 'meta_ads',
      origin_label: 'Instagram',
      ad_id: 'ad-10'
    )
  end

  it 'retries when source_id message has not been created yet for a returning contact and applies on final attempt' do
    prior_conversation = create(
      :conversation,
      account: account,
      inbox: inbox,
      status: :resolved,
      additional_attributes: { whatsapp_jid: jid }
    )

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        described_class.new.perform(inbox.id, [jid], 'new-msg-99', attribution, referral)
      end.to raise_error(Ryze::ApplyAdOriginJob::RetryableLookupError)
      expect(prior_conversation.reload.custom_attributes).to be_blank

      final_job = described_class.new(inbox.id, [jid], 'new-msg-99', attribution, referral)
      final_job.executions = 6
      final_job.perform_now
      expect(prior_conversation.reload.custom_attributes['session_origin_channel']).to eq('meta_ads')
    end
  end

  it 'does not downgrade a Meta CTWA ad to Instagram when the message contains an organic text phrase' do
    meta_attribution = { 'origin_channel' => 'meta_ads', 'origin_source' => 'meta', 'origin_medium' => 'cpc', 'ad_id' => 'ad-meta-1' }
    conversation = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid })
    create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      message_type: :incoming,
      source_id: 'msg-phrase',
      content: 'Olá, vim pelo Instagram saber sobre passeios'
    )

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(inbox.id, [jid], 'msg-phrase', meta_attribution, referral)
    end

    expect(conversation.reload.psr_conversation_attribution).to have_attributes(
      resolution_method: 'ad_payload',
      origin_channel: 'meta_ads',
      origin_label: 'Meta Ads',
      utm_source: 'meta',
      utm_medium: 'cpc'
    )
  end
end
