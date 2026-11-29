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
end
