require 'rails_helper'

RSpec.describe Psr::TravelDatesExtractionJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5573999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox).reload }
  let(:user) { create(:user, account: account) }
  let(:settings_double) { instance_double(Psr::Ai::Settings, configured_for?: true) }

  before do
    allow(settings_double).to receive(:auto_travel_dates_enabled?) { ENV['PSR_AI_AUTO_TRAVEL_DATES_ENABLED'] == 'true' }
    allow(Psr::Ai::Settings).to receive(:new).with(account).and_return(settings_double)
  end

  after do
    Redis::Alfred.delete("#{Psr::TravelDates::AutoTriggerService::DEBOUNCE_KEY_PREFIX}#{conversation.id}")
    Redis::Alfred.delete("#{Psr::TravelDates::AutoTriggerService::RESCHEDULE_KEY_PREFIX}#{conversation.id}")
  end

  describe 'opt-in automatic trigger (AutoTriggerService + MessageBuilder + AudioTranscription)' do
    it 'is disabled by default and performs zero Redis or job work' do
      debounce_prefix = Psr::TravelDates::AutoTriggerService::DEBOUNCE_KEY_PREFIX
      allow(Redis::Alfred).to receive(:set).and_call_original
      params = ActionController::Parameters.new(content: 'Chegamos dia 24/12 e voltamos 31/12', message_type: 'incoming')

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil) do
        expect { Messages::MessageBuilder.new(user, conversation, params).perform }.not_to have_enqueued_job(described_class)
      end

      expect(Redis::Alfred).not_to have_received(:set).with(a_string_starting_with(debounce_prefix), any_args)
    end

    it 'stops immediately without enqueueing when both future travel dates are already present on the contact' do
      debounce_prefix = Psr::TravelDates::AutoTriggerService::DEBOUNCE_KEY_PREFIX
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current + 10.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current + 17.days).iso8601}T12:00:00.000Z"
                      })
      allow(Redis::Alfred).to receive(:set).and_call_original
      params = ActionController::Parameters.new(content: 'Chegamos dia 24/12 e voltamos 31/12', message_type: 'incoming')

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect { Messages::MessageBuilder.new(user, conversation, params).perform }.not_to have_enqueued_job(described_class)
      end

      expect(Redis::Alfred).not_to have_received(:set).with(a_string_starting_with(debounce_prefix), any_args)
    end

    it 'allows re-extraction when saved travel dates are in the past' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current - 20.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current - 10.days).iso8601}T12:00:00.000Z"
                      })
      params = ActionController::Parameters.new(content: 'Vamos voltar dia 24/12', message_type: 'incoming')

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect do
          Messages::MessageBuilder.new(user, conversation, params).perform
        end.to have_enqueued_job(described_class).with(conversation.id).on_queue('low').exactly(:once)
      end
    end

    it 'allows re-extraction when contact has future dates but the message explicitly mentions rescheduling' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current + 10.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current + 17.days).iso8601}T12:00:00.000Z"
                      })
      params = ActionController::Parameters.new(content: 'Precisamos remarcar a viagem para dia 28/12', message_type: 'incoming')

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect do
          Messages::MessageBuilder.new(user, conversation, params).perform
        end.to have_enqueued_job(described_class).with(conversation.id, allow_existing_dates: true).on_queue('low').exactly(:once)
      end
    end

    it 'treats a past arrival date without departure date as past trip dates' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current - 5.days).iso8601}T12:00:00.000Z"
                      })

      expect(Psr::TravelDates::AutoTriggerService.past_trip_dates?(contact)).to be(true)
    end

    it 'debounces per conversation and enqueues on queue :low when enabled and heuristic matches' do
      first_params = ActionController::Parameters.new(content: 'Chegamos dia 24/12', message_type: 'incoming')
      second_params = ActionController::Parameters.new(content: 'Voltamos dia 31/12', message_type: 'incoming')

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect do
          Messages::MessageBuilder.new(user, conversation, first_params).perform
          Messages::MessageBuilder.new(user, conversation, second_params).perform
        end.to have_enqueued_job(described_class).with(conversation.id).on_queue('low').exactly(:once)
      end
    end

    it 'skips non-matching heuristic text, private notes, and WhatsApp groups' do
      group_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: inbox, source_id: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_ci.contact, contact_inbox: group_ci)

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        generic = ActionController::Parameters.new(content: 'Oi, tudo bem?', message_type: 'incoming')
        note = ActionController::Parameters.new(content: 'Chega dia 24/12', message_type: 'incoming', private: true)
        group_msg = ActionController::Parameters.new(content: 'Chegamos dia 24/12', message_type: 'incoming')

        expect { Messages::MessageBuilder.new(user, conversation, generic).perform }.not_to have_enqueued_job(described_class)
        expect { Messages::MessageBuilder.new(user, conversation, note).perform }.not_to have_enqueued_job(described_class)
        expect { Messages::MessageBuilder.new(user, group_conv, group_msg).perform }.not_to have_enqueued_job(described_class)
      end
    end

    it 'enqueues extraction when Ryze::AudioTranscription finishes as completed with matching date text' do
      message = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                 message_type: :incoming, content: nil)
      attachment = message.attachments.create!(account: account, file_type: :audio)
      transcription = Ryze::AudioTranscription.create!(attachment: attachment, status: :pending)
      attempt = transcription.claim!

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect do
          transcription.finish!(attempt, :completed, text: 'Chegamos dia 24/12 e ficamos 7 dias')
        end.to have_enqueued_job(described_class).with(conversation.id).exactly(:once)
      end
    end
  end

  describe '#perform' do
    let(:extractor) { instance_double(Psr::TravelDates::ExtractorService) }

    before do
      allow(Psr::TravelDates::ExtractorService).to receive(:new).and_return(extractor)
    end

    it 'does nothing when PSR_AI_AUTO_TRAVEL_DATES_ENABLED is not true' do
      expect(Psr::TravelDates::ExtractorService).not_to receive(:new)

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'false') do
        described_class.perform_now(conversation.id)
      end
    end

    it 'skips LLM immediately when both future dates are already filled on contact' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current + 10.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current + 17.days).iso8601}T12:00:00.000Z"
                      })
      expect(Psr::TravelDates::ExtractorService).not_to receive(:new)

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id)
      end
    end

    it 'runs extraction when saved travel dates are in the past or allow_existing_dates is true' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current - 20.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current - 10.days).iso8601}T12:00:00.000Z"
                      })
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: nil, fim_da_viagem: nil, confidence: 'low', evidence: nil, interests: [] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id)
        contact.update!(custom_attributes: {
                          'data_de_chegada' => "#{(Date.current + 10.days).iso8601}T12:00:00.000Z",
                          'fim_da_viagem' => "#{(Date.current + 17.days).iso8601}T12:00:00.000Z"
                        })
        described_class.perform_now(conversation.id, allow_existing_dates: true)
      end

      expect(Psr::TravelDates::ExtractorService).to have_received(:new).with(conversation: conversation, limit: 12).twice
      expect(conversation.reload.additional_attributes['psr_travel_dates_auto_attempts']).to eq(2)
    end

    it 'uses compact window (limit: 12), auto-applies high-confidence dates, and enforces the 2-attempt cap' do
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: nil, fim_da_viagem: nil, confidence: 'low', evidence: nil, interests: [] },
        { data_de_chegada: '2026-12-24', fim_da_viagem: nil, confidence: 'high', evidence: 'Chego 24/12', interests: ['Trancoso'] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        3.times { described_class.perform_now(conversation.id) }
      end

      expect(Psr::TravelDates::ExtractorService).to have_received(:new).with(conversation: conversation, limit: 12).twice
      expect(conversation.reload.additional_attributes['psr_travel_dates_auto_attempts']).to eq(2)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-24T12:00:00.000Z')
    end

    it 'rescues provider RequestError without raising and refunds the attempt for future runs' do
      call_count = 0
      allow(extractor).to receive(:call) do
        call_count += 1
        raise Psr::Ai::Client::RequestError, 'Upstream timeout' if call_count == 1

        { data_de_chegada: '2026-12-24', fim_da_viagem: nil, confidence: 'high', evidence: 'Chego 24/12', interests: [] }
      end

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        expect { described_class.perform_now(conversation.id) }.not_to raise_error
        expect(conversation.reload.additional_attributes['psr_travel_dates_auto_attempts']).to eq(0)

        described_class.perform_now(conversation.id)
      end

      expect(conversation.reload.additional_attributes['psr_travel_dates_auto_attempts']).to eq(1)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-24T12:00:00.000Z')
    end

    it 'respects account-level auto_travel_dates_enabled toggle when ENV is unset or opposite' do
      allow(settings_double).to receive(:auto_travel_dates_enabled?).and_return(true)
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: '2027-02-10', fim_da_viagem: '2027-02-15', confidence: 'high', evidence: '10/02 a 15/02', interests: [] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil) do
        described_class.perform_now(conversation.id)
      end

      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-02-10T12:00:00.000Z')
    end

    it 'force-replaces past trip dates with new non-past dates and clears pending suggestion' do
      contact.update!(custom_attributes: {
                        'data_de_chegada' => "#{(Date.current - 30.days).iso8601}T12:00:00.000Z",
                        'fim_da_viagem' => "#{(Date.current - 20.days).iso8601}T12:00:00.000Z"
                      })
      conversation.update!(additional_attributes: { Psr::TravelDates::PendingSuggestionStore::ATTR_KEY => { 'status' => 'suggestion' } })
      future_start = (Date.current + 30.days).iso8601
      future_end = (Date.current + 35.days).iso8601
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: future_start, fim_da_viagem: future_end, confidence: 'high', evidence: 'Nova viagem', interests: ['Trancoso'] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id)
      end

      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{future_start}T12:00:00.000Z")
      expect(contact.custom_attributes['fim_da_viagem']).to eq("#{future_end}T12:00:00.000Z")
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end

    it 'auto-updates AI-only future dates on reschedule and clears any pending suggestion' do
      old_start = (Date.current + 10.days).iso8601
      old_end = (Date.current + 15.days).iso8601
      new_start = (Date.current + 40.days).iso8601
      new_end = (Date.current + 45.days).iso8601
      Psr::TravelDates::ContactUpdater.new(contact).update(
        dates: { data_de_chegada: old_start, fim_da_viagem: old_end },
        source: 'ai'
      )
      conversation.update!(additional_attributes: { Psr::TravelDates::PendingSuggestionStore::ATTR_KEY => { 'status' => 'suggestion' } })
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: new_start, fim_da_viagem: new_end, confidence: 'high', evidence: 'Remarcou viagem', interests: ['Arraial'] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id, allow_existing_dates: true)
      end

      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{new_start}T12:00:00.000Z")
      expect(contact.custom_attributes['fim_da_viagem']).to eq("#{new_end}T12:00:00.000Z")
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end

    it 'preserves manual/viari future dates on reschedule and persists a pending suggestion' do
      old_start = (Date.current + 10.days).iso8601
      old_end = (Date.current + 15.days).iso8601
      new_start = (Date.current + 40.days).iso8601
      new_end = (Date.current + 45.days).iso8601
      Psr::TravelDates::ContactUpdater.new(contact).update(
        dates: { data_de_chegada: old_start, fim_da_viagem: old_end },
        source: 'viari',
        force: true
      )
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: new_start, fim_da_viagem: new_end, confidence: 'high', evidence: 'Cliente remarcou', interests: ['Trancoso'] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id, allow_existing_dates: true)
      end

      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{old_start}T12:00:00.000Z")
      pending_suggestion = Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)
      expect(pending_suggestion).to include(
        'status' => 'suggestion',
        'source' => 'auto_reschedule',
        'conflict' => true,
        'incoherent_with_existing' => false,
        'extracted' => { 'data_de_chegada' => new_start, 'fim_da_viagem' => new_end },
        'existing' => { 'data_de_chegada' => old_start, 'fim_da_viagem' => old_end }
      )
    end

    it 'persists an incoherent pending suggestion when reschedule partial date inverts manual opposite date' do
      old_start = (Date.current + 20.days).iso8601
      new_end = (Date.current + 10.days).iso8601
      Psr::TravelDates::ContactUpdater.new(contact).update(dates: { data_de_chegada: old_start }, source: 'manual', force: true)
      allow(extractor).to receive(:call).and_return(
        { data_de_chegada: nil, fim_da_viagem: new_end, confidence: 'high', evidence: 'Volta antecipada', interests: [] }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id, allow_existing_dates: true)
      end

      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{old_start}T12:00:00.000Z")
      pending_suggestion = Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)
      expect(pending_suggestion).to include(
        'status' => 'suggestion',
        'source' => 'auto_reschedule',
        'incoherent_with_existing' => true,
        'extracted' => { 'data_de_chegada' => nil, 'fim_da_viagem' => new_end }
      )
    end

    it 'ignores extracted past dates during reschedule when contact already has future dates' do
      future_start = (Date.current + 20.days).iso8601
      future_end = (Date.current + 25.days).iso8601
      Psr::TravelDates::ContactUpdater.new(contact).update(
        dates: { data_de_chegada: future_start, fim_da_viagem: future_end },
        source: 'manual',
        force: true
      )
      allow(extractor).to receive(:call).and_return(
        {
          data_de_chegada: (Date.current - 30.days).iso8601,
          fim_da_viagem: (Date.current - 25.days).iso8601,
          confidence: 'high',
          evidence: 'Viagem antiga',
          interests: []
        }
      )

      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        described_class.perform_now(conversation.id, allow_existing_dates: true)
      end

      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{future_start}T12:00:00.000Z")
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end
  end
end
