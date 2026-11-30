require 'rails_helper'

RSpec.describe Messages::MessageBuilder do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox).reload }
  let(:user) { create(:user, account: account) }

  after { Redis::Alfred.delete("PSR_ATTRIBUTION_DEFS:#{account.id}:v1") }

  it 'does zero Redis or job work when PSR_ATTRIBUTION_ENABLED is disabled' do
    allow(Redis::Alfred).to receive(:set)
    params = ActionController::Parameters.new(content: 'Ola (ref: PROMO26)', message_type: 'incoming')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      expect { described_class.new(user, conversation, params).perform }.not_to have_enqueued_job(Psr::ApplyRefCodeAttributionJob)
    end

    expect(Redis::Alfred).not_to have_received(:set)
  end

  it 'does zero Redis or job work when message contains no ref code' do
    allow(Redis::Alfred).to receive(:set)
    params = ActionController::Parameters.new(content: 'Mensagem comum sem codigo', message_type: 'incoming')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect { described_class.new(user, conversation, params).perform }.not_to have_enqueued_job(Psr::ApplyRefCodeAttributionJob)
    end

    expect(Redis::Alfred).not_to have_received(:set)
  end

  it 'enqueues Psr::ApplyRefCodeAttributionJob once on replay for single ref code' do
    params = ActionController::Parameters.new(
      content: 'Vim pelo site [ref: lp2026]',
      message_type: 'incoming',
      source_id: 'wa-ref-1'
    )

    message = nil
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        message = described_class.new(user, conversation, params).perform
        described_class.new(user, conversation, params).perform
      end.to have_enqueued_job(Psr::ApplyRefCodeAttributionJob).exactly(1).times
    end

    expect(Psr::ApplyRefCodeAttributionJob).to have_been_enqueued.with(message.id, 'LP2026')
    Redis::Alfred.delete("PSR_REF_CODE_MSG:#{message.id}")
  end

  it 'skips ambiguous multiple distinct ref codes, private notes, and outgoing messages' do
    ambiguous = ActionController::Parameters.new(content: '(ref: CODE1) (ref: CODE2)', message_type: 'incoming')
    private_note = ActionController::Parameters.new(content: '(ref: CODE1)', message_type: 'incoming', private: true)
    outgoing = ActionController::Parameters.new(content: '(ref: CODE1)', message_type: 'outgoing')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect { described_class.new(user, conversation, ambiguous).perform }.not_to have_enqueued_job(Psr::ApplyRefCodeAttributionJob)
      expect { described_class.new(user, conversation, private_note).perform }.not_to have_enqueued_job(Psr::ApplyRefCodeAttributionJob)
      expect { described_class.new(user, conversation, outgoing).perform }.not_to have_enqueued_job(Psr::ApplyRefCodeAttributionJob)
    end
  end

  it 'still persists message when Redis fails during ref code dedup' do
    allow(Redis::Alfred).to receive(:set).and_raise(Redis::CannotConnectError)
    allow(Rails.logger).to receive(:warn)
    params = ActionController::Parameters.new(content: '(ref: SAFE99)', message_type: 'incoming')

    message = with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.new(user, conversation, params).perform
    end

    expect(message).to be_persisted
    expect(Rails.logger).to have_received(:warn).with(/PSR ref code attribution could not be queued/)
  end

  it 'accepts symbol incoming message_type and respects RYZE_INBOX_ID when configured' do
    symbol_params = ActionController::Parameters.new(content: '(ref: SYM01)', message_type: :incoming)
    other_inbox = create(:channel_api, account: account).inbox
    other_contact_inbox = create(:contact_inbox, contact: contact, inbox: other_inbox, source_id: 'other-src')
    other_conversation = create(:conversation, account: account, inbox: other_inbox, contact: contact, contact_inbox: other_contact_inbox)

    ryze_msg = nil
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true', RYZE_INBOX_ID: inbox.id.to_s) do
      expect do
        described_class.new(user, other_conversation, symbol_params).perform
      end.not_to have_enqueued_job(Psr::ApplyRefCodeAttributionJob)

      expect do
        ryze_msg = described_class.new(user, conversation, symbol_params).perform
      end.to have_enqueued_job(Psr::ApplyRefCodeAttributionJob).once
    end

    Redis::Alfred.delete("PSR_REF_CODE_MSG:#{ryze_msg.id}")
  end

  it 'releases dedup key when enqueue fails so a later attempt can enqueue' do
    allow(Psr::ApplyRefCodeAttributionJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError)
    allow(Rails.logger).to receive(:warn)
    params = ActionController::Parameters.new(content: '(ref: RETRY99)', message_type: 'incoming')

    message = with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.new(user, conversation, params).perform
    end

    expect(Redis::Alfred.get("PSR_REF_CODE_MSG:#{message.id}")).to be_nil
  end

  it 'enqueues Psr::ApplyTextAttributionJob once on replay for matching text without ref code' do
    params = ActionController::Parameters.new(
      content: 'Olá, vim pelo Site!',
      message_type: 'incoming',
      source_id: 'wa-text-1'
    )

    message = nil
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        message = described_class.new(user, conversation, params).perform
        described_class.new(user, conversation, params).perform
      end.to have_enqueued_job(Psr::ApplyTextAttributionJob).exactly(1).times
    end

    expect(Psr::ApplyTextAttributionJob).to have_been_enqueued.with(message.id)
    Redis::Alfred.delete("PSR_TEXT_ATTR_MSG:#{message.id}")
  end

  it 'does not enqueue Psr::ApplyTextAttributionJob when ref_code is present or message is private/outgoing/historical' do
    with_ref = ActionController::Parameters.new(content: 'vim pelo Site (ref: LP2026)', message_type: 'incoming')
    private_note = ActionController::Parameters.new(content: 'vim pelo Site', message_type: 'incoming', private: true)
    outgoing = ActionController::Parameters.new(content: 'vim pelo Site', message_type: 'outgoing')
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming,
                     source_id: 'wa-hist-1', content: 'vim pelo Site', additional_attributes: { ryze_historical_sync: true })
    historical = ActionController::Parameters.new(content: 'vim pelo Site', message_type: 'incoming', source_id: 'wa-hist-1')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      [with_ref, private_note, outgoing, historical].each do |msg_params|
        expect { described_class.new(user, conversation, msg_params).perform }.not_to have_enqueued_job(Psr::ApplyTextAttributionJob)
      end
    end
  end

  it 'releases text attribution dedup key when enqueue fails' do
    allow(Psr::ApplyTextAttributionJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError)
    allow(Rails.logger).to receive(:warn)
    params = ActionController::Parameters.new(content: 'vim pelo TikTok', message_type: 'incoming')

    message = with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.new(user, conversation, params).perform
    end

    expect(Redis::Alfred.get("PSR_TEXT_ATTR_MSG:#{message.id}")).to be_nil
    expect(Rails.logger).to have_received(:warn).with(/PSR text attribution could not be queued/)
  end
end
