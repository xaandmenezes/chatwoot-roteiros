require 'rails_helper'

RSpec.describe Psr::ConversationRecapJob do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: :open) }
  let(:settings_double) do
    instance_double(
      Psr::Ai::Settings,
      feature_configured_fast?: true,
      auto_recap_enabled?: true,
      auto_travel_dates_enabled?: true,
      recap_daily_account_limit: 150
    )
  end
  let(:eligibility_double) { instance_double(Psr::Recap::EligibilityService, evaluate: { eligible: true, mode: :full, reason: nil }) }
  let(:generator_double) { instance_double(Psr::Recap::GeneratorService) }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    allow(Psr::Ai::Settings).to receive(:new).with(account).and_return(settings_double)
    allow(Psr::Recap::EligibilityService).to receive(:new).and_return(eligibility_double)
    allow(Psr::Recap::GeneratorService).to receive(:new).and_return(generator_double)
    Redis::Alfred.set(Psr::Recap::TriggerService.inflight_key(conversation.id), '1', ex: 90)
  end

  after do
    Psr::Recap::TriggerService.release_inflight!(conversation.id)
    Redis::Alfred.delete(Psr::Recap::TriggerService.daily_account_key(account.id))
  end

  describe '#perform' do
    it 'persists recap, updates daily counters, releases inflight lock, and dispatches psr_recap.updated' do
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Cliente busca passeio para Trancoso em dezembro.',
        latest_message_id: 9821,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

      described_class.perform_now(conversation.id, force: false)

      recap = conversation.reload.psr_conversation_recap
      expect(recap).to have_attributes(
        summary_text: 'Cliente busca passeio para Trancoso em dezembro.',
        last_message_id: 9821,
        status: 'idle',
        last_error: nil,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        incremental_updates_count: 0,
        daily_updates_date: Date.current,
        daily_updates_count: 1
      )
      expect(recap.generated_at).to be_present
      expect(Psr::Recap::TriggerService.account_daily_count(account)).to eq(1)
      expect(Redis::Alfred.get(Psr::Recap::TriggerService.inflight_key(conversation.id))).to be_nil
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::PSR_RECAP_UPDATED,
        kind_of(ActiveSupport::TimeWithZone),
        hash_including(conversation: conversation, recap: recap)
      )
    end

    it 'preserves existing summary_text when incremental generator reports changed: false' do
      recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Resumo anterior mantido.',
        last_message_id: 100,
        incremental_updates_count: 2,
        status: 'updating'
      )
      allow(eligibility_double).to receive(:evaluate).and_return(eligible: true, mode: :incremental, reason: nil)
      allow(generator_double).to receive(:call).and_return(
        changed: false,
        summary: 'Texto alternativo ignorado.',
        latest_message_id: 150,
        mode: :incremental,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      described_class.perform_now(conversation.id, force: false)

      expect(recap.reload).to have_attributes(
        summary_text: 'Resumo anterior mantido.',
        last_message_id: 150,
        incremental_updates_count: 3,
        status: 'idle'
      )
    end

    it 'runs in full mode and bypasses auto caps when force: true' do
      allow(settings_double).to receive(:auto_recap_enabled?).and_return(false)
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Recap manual atualizado.',
        latest_message_id: 500,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      described_class.perform_now(conversation.id, force: true)

      recap = conversation.reload.psr_conversation_recap
      expect(Psr::Recap::GeneratorService).to have_received(:new).with(conversation: conversation, recap: recap, mode: :full)
      expect(recap.summary_text).to eq('Recap manual atualizado.')
      expect(recap.daily_updates_count).to eq(0)
      expect(Psr::Recap::TriggerService.account_daily_count(account)).to eq(0)
    end

    it 'reverts updating status to idle without calling generator if re-check becomes ineligible' do
      recap = Psr::ConversationRecap.create!(conversation: conversation, status: 'updating')
      allow(eligibility_double).to receive(:evaluate).and_return(eligible: false, reason: :not_open)

      described_class.perform_now(conversation.id, force: false)

      expect(Psr::Recap::GeneratorService).not_to have_received(:new)
      expect(recap.reload.status).to eq('idle')
      expect(Redis::Alfred.get(Psr::Recap::TriggerService.inflight_key(conversation.id))).to be_nil
    end

    it 'marks failed, refunds daily quota, releases inflight lock, and broadcasts on RequestError' do
      allow(generator_double).to receive(:call).and_raise(Psr::Ai::Client::RequestError, 'Provider timeout')
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

      described_class.perform_now(conversation.id, force: false)

      recap = conversation.reload.psr_conversation_recap
      expect(recap).to have_attributes(status: 'failed', last_error: 'request_failed')
      expect(Psr::Recap::TriggerService.account_daily_count(account)).to eq(0)
      expect(Redis::Alfred.get(Psr::Recap::TriggerService.inflight_key(conversation.id))).to be_nil
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::PSR_RECAP_UPDATED,
        kind_of(ActiveSupport::TimeWithZone),
        hash_including(conversation: conversation, recap: recap)
      )
    end

    it 'broadcasts psr_recap.updated via ActionCableListener with conversation display_id' do
      recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Recap pronto.',
        status: 'idle',
        last_message_id: 77,
        generated_at: Time.zone.parse('2026-12-13T22:10:00Z')
      )
      event = Events::Base.new(Events::Types::PSR_RECAP_UPDATED, Time.zone.now, conversation: conversation, recap: recap)

      expect do
        ActionCableListener.instance.psr_recap_updated(event)
      end.to have_enqueued_job(ActionCableBroadcastJob).with(
        array_including(agent.pubsub_token),
        Events::Types::PSR_RECAP_UPDATED,
        hash_including(
          conversation_id: conversation.display_id,
          summary_text: 'Recap pronto.',
          status: 'idle',
          generated_at: '2026-12-13T22:10:00Z',
          last_message_id: 77,
          last_error: nil,
          account_id: account.id
        )
      )
    end

    it 'automatically populates contact travel dates from unified Recap output when auto_travel_dates_enabled is true' do
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Graziela fica no Shalimar de 06/01 a 13/01.',
        travel_dates: {
          data_de_chegada: '2027-01-06',
          fim_da_viagem: '2027-01-13',
          confidence: 'high',
          evidence: 'Hospedada de 06/01 a 13/01',
          interests: ['Coroa Vermelha']
        },
        latest_message_id: 9900,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      described_class.perform_now(conversation.id, force: false)

      expect(contact.reload.custom_attributes).to include(
        'data_de_chegada' => '2027-01-06T12:00:00.000Z',
        'fim_da_viagem' => '2027-01-13T12:00:00.000Z'
      )
    end

    it 'does not modify contact travel dates when auto_travel_dates_enabled is false' do
      allow(settings_double).to receive(:auto_travel_dates_enabled?).and_return(false)
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Graziela fica no Shalimar de 06/01 a 13/01.',
        travel_dates: {
          data_de_chegada: '2027-01-06',
          fim_da_viagem: '2027-01-13',
          confidence: 'high',
          evidence: 'Hospedada de 06/01 a 13/01',
          interests: []
        },
        latest_message_id: 9901,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      described_class.perform_now(conversation.id, force: false)

      expect(contact.reload.custom_attributes).not_to include('data_de_chegada')
    end

    it 'preserves manual future dates and saves a pending reschedule suggestion without breaking Recap persistence' do
      existing_start = (Date.current + 10.days).iso8601
      existing_end = (Date.current + 15.days).iso8601
      contact.update!(
        custom_attributes: {
          'data_de_chegada' => "#{existing_start}T12:00:00.000Z",
          'fim_da_viagem' => "#{existing_end}T12:00:00.000Z"
        }
      )
      new_start = (Date.current + 25.days).iso8601
      new_end = (Date.current + 30.days).iso8601
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Cliente remarcou viagem.',
        travel_dates: {
          data_de_chegada: new_start,
          fim_da_viagem: new_end,
          confidence: 'high',
          evidence: 'Remarcou datas',
          interests: []
        },
        latest_message_id: 9902,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      described_class.perform_now(conversation.id, force: false)

      expect(conversation.reload.psr_conversation_recap.summary_text).to eq('Cliente remarcou viagem.')
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{existing_start}T12:00:00.000Z")
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation)).to include(
        'status' => 'suggestion',
        'source' => 'auto_reschedule',
        'extracted' => { 'data_de_chegada' => new_start, 'fim_da_viagem' => new_end }
      )
    end

    it 'saves a medium-confidence pending suggestion and broadcasts it via psr_recap.updated' do
      future_start = (Date.current + 25.days).iso8601
      future_end = (Date.current + 30.days).iso8601
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Cliente comentou possível viagem no próximo mês.',
        travel_dates: {
          data_de_chegada: future_start,
          fim_da_viagem: future_end,
          confidence: 'medium',
          evidence: 'Datas inferidas na conversa',
          interests: ['Arraial']
        },
        latest_message_id: 9904,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      expect do
        described_class.perform_now(conversation.id, force: false)
      end.to have_enqueued_job(ActionCableBroadcastJob).with(
        array_including(agent.pubsub_token),
        Events::Types::PSR_RECAP_UPDATED,
        hash_including(
          conversation_id: conversation.display_id,
          pending_travel_dates_suggestion: hash_including(
            'status' => 'suggestion',
            'source' => 'auto_suggestion',
            'conflict' => false,
            'confidence' => 'medium',
            'extracted' => { 'data_de_chegada' => future_start, 'fim_da_viagem' => future_end }
          )
        )
      )
      expect(contact.reload.custom_attributes).not_to include('data_de_chegada')
    end

    it 'still persists and broadcasts the Recap if travel dates sync raises unexpectedly' do
      applier_double = instance_double(Psr::TravelDates::AutoApplier)
      allow(Psr::TravelDates::AutoApplier).to receive(:new).and_return(applier_double)
      allow(applier_double).to receive(:apply).and_raise(StandardError, 'boom')
      allow(generator_double).to receive(:call).and_return(
        changed: true,
        summary: 'Recap salvo mesmo se sync de datas falhar.',
        travel_dates: { data_de_chegada: '2027-01-06', fim_da_viagem: '2027-01-13', confidence: 'high' },
        latest_message_id: 9903,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

      described_class.perform_now(conversation.id, force: false)

      expect(conversation.reload.psr_conversation_recap.summary_text).to eq('Recap salvo mesmo se sync de datas falhar.')
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::PSR_RECAP_UPDATED,
        kind_of(ActiveSupport::TimeWithZone),
        hash_including(conversation: conversation)
      )
    end
  end
end
