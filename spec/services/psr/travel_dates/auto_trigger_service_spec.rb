require 'rails_helper'

RSpec.describe Psr::TravelDates::AutoTriggerService do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5573999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox).reload }
  let(:settings_double) { instance_double(Psr::Ai::Settings, configured_for?: true, auto_travel_dates_enabled?: true) }

  after do
    Redis::Alfred.delete("#{described_class::DEBOUNCE_KEY_PREFIX}#{conversation.id}")
    Redis::Alfred.delete("#{described_class::RESCHEDULE_KEY_PREFIX}#{conversation.id}")
  end

  describe '.enabled?' do
    it 'falls back to ENV when account is nil or has no stored automation toggle' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil) do
        expect(described_class.enabled?).to be(false)
        expect(described_class.enabled?(account)).to be(false)
      end

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect(described_class.enabled?).to be(true)
        expect(described_class.enabled?(account)).to be(true)
      end
    end

    it 'respects explicit account automation setting over ENV in both directions' do
      account.update!(
        internal_attributes: account.internal_attributes.merge(
          Psr::Ai::Settings::KEY => { 'automation' => { 'auto_travel_dates_enabled' => true } }
        )
      )
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil) do
        expect(described_class.enabled?(account)).to be(true)
      end

      account.update!(
        internal_attributes: account.internal_attributes.merge(
          Psr::Ai::Settings::KEY => { 'automation' => { 'auto_travel_dates_enabled' => false } }
        )
      )
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect(described_class.enabled?(account)).to be(false)
      end
    end
  end

  describe '.enqueue_for_conversation' do
    before do
      allow(Psr::Ai::Settings).to receive(:new).with(account).and_return(settings_double)
    end

    it 'supports 2-message reschedule burst by setting a Redis flag on msg 1 and enqueueing on msg 2' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current + 10.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current + 17.days).iso8601}T12:00:00.000Z"
                      })
      reschedule_key = "#{described_class::RESCHEDULE_KEY_PREFIX}#{conversation.id}"

      first_result = nil
      expect do
        first_result = described_class.enqueue_for_conversation(conversation, text: 'Preciso remarcar nossa viagem')
      end.not_to have_enqueued_job(Psr::TravelDatesExtractionJob)

      expect(first_result).to be(false)
      expect(Redis::Alfred.get(reschedule_key)).to eq('1')

      second_result = nil
      expect do
        second_result = described_class.enqueue_for_conversation(conversation, text: 'Para 10/02 a 15/02')
      end.to have_enqueued_job(Psr::TravelDatesExtractionJob).with(conversation.id, allow_existing_dates: true).on_queue('low').exactly(:once)

      expect(second_result).to be(true)
      expect(Redis::Alfred.get(reschedule_key)).to be_nil
    end

    it 'does not set a reschedule flag when the conversation has reached max auto attempts' do
      conversation.update!(additional_attributes: { described_class::ATTEMPTS_KEY => described_class::MAX_AUTO_ATTEMPTS })
      reschedule_key = "#{described_class::RESCHEDULE_KEY_PREFIX}#{conversation.id}"

      expect(described_class.enqueue_for_conversation(conversation, text: 'Preciso remarcar nossa viagem')).to be(false)
      expect(Redis::Alfred.get(reschedule_key)).to be_nil
    end

    it 'does not enqueue when account-level auto_travel_dates_enabled is false' do
      disabled_settings = instance_double(Psr::Ai::Settings, configured_for?: true, auto_travel_dates_enabled?: false)
      allow(Psr::Ai::Settings).to receive(:new).with(account).and_return(disabled_settings)

      result = nil
      expect do
        result = described_class.enqueue_for_conversation(conversation, text: 'Chegamos dia 24/12')
      end.not_to have_enqueued_job(Psr::TravelDatesExtractionJob)
      expect(result).to be(false)
    end
  end
end
