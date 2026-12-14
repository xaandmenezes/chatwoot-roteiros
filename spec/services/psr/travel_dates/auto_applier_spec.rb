require 'rails_helper'

RSpec.describe Psr::TravelDates::AutoApplier do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5573999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox).reload }

  describe '#apply' do
    it 'fills empty contact travel dates when confidence is high' do
      result = {
        data_de_chegada: '2027-01-06',
        fim_da_viagem: '2027-01-13',
        confidence: 'high',
        evidence: 'Hospedada no Shalimar de 06/01 a 13/01',
        interests: ['Coroa Vermelha', 'Trancoso']
      }

      outcome = described_class.new(conversation, allow_existing_dates: true).apply(result)

      expect(outcome[:status]).to eq(:updated)
      expect(contact.reload.custom_attributes).to include(
        'data_de_chegada' => '2027-01-06T12:00:00.000Z',
        'fim_da_viagem' => '2027-01-13T12:00:00.000Z'
      )
      expect(contact.additional_attributes.dig('psr_travel_dates_meta', 'interests')).to eq(['Coroa Vermelha', 'Trancoso'])
    end

    it 'replaces past trip dates automatically when newly extracted dates are in the future' do
      contact.update!(
        custom_attributes: {
          'data_de_chegada' => "#{(Date.current - 30.days).iso8601}T12:00:00.000Z",
          'fim_da_viagem' => "#{(Date.current - 23.days).iso8601}T12:00:00.000Z"
        }
      )
      future_start = (Date.current + 20.days).iso8601
      future_end = (Date.current + 27.days).iso8601
      result = {
        data_de_chegada: future_start,
        fim_da_viagem: future_end,
        confidence: 'high',
        evidence: 'Nova viagem confirmada',
        interests: []
      }

      outcome = described_class.new(conversation, allow_existing_dates: true).apply(result)

      expect(outcome[:status]).to eq(:updated)
      expect(contact.reload.custom_attributes).to include(
        'data_de_chegada' => "#{future_start}T12:00:00.000Z",
        'fim_da_viagem' => "#{future_end}T12:00:00.000Z"
      )
    end

    it 'preserves manual future dates and persists a pending suggestion when rescheduling conflicts' do
      existing_start = (Date.current + 15.days).iso8601
      existing_end = (Date.current + 20.days).iso8601
      contact.update!(
        custom_attributes: {
          'data_de_chegada' => "#{existing_start}T12:00:00.000Z",
          'fim_da_viagem' => "#{existing_end}T12:00:00.000Z"
        }
      )
      new_start = (Date.current + 30.days).iso8601
      new_end = (Date.current + 36.days).iso8601
      result = {
        data_de_chegada: new_start,
        fim_da_viagem: new_end,
        confidence: 'high',
        evidence: 'Cliente remarcou viagem',
        interests: []
      }

      outcome = described_class.new(conversation, allow_existing_dates: true).apply(result)

      expect(outcome[:status]).to eq(:conflict)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq("#{existing_start}T12:00:00.000Z")
      pending = Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)
      expect(pending).to include(
        'status' => 'suggestion',
        'source' => 'auto_reschedule',
        'extracted' => { 'data_de_chegada' => new_start, 'fim_da_viagem' => new_end }
      )
    end

    it 'skips extracted past dates when the contact already has future travel dates' do
      existing_start = (Date.current + 15.days).iso8601
      existing_end = (Date.current + 20.days).iso8601
      contact.update!(
        custom_attributes: {
          'data_de_chegada' => "#{existing_start}T12:00:00.000Z",
          'fim_da_viagem' => "#{existing_end}T12:00:00.000Z"
        }
      )
      result = {
        data_de_chegada: (Date.current - 20.days).iso8601,
        fim_da_viagem: (Date.current - 15.days).iso8601,
        confidence: 'high',
        evidence: 'Viagem anterior citada no histórico',
        interests: []
      }

      outcome = described_class.new(conversation, allow_existing_dates: true).apply(result)

      expect(outcome).to eq(status: :skipped)
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end

    it 'saves a non-conflicting pending suggestion for medium-confidence future dates when contact has no dates' do
      future_start = (Date.current + 30.days).iso8601
      future_end = (Date.current + 35.days).iso8601
      result = {
        data_de_chegada: future_start,
        fim_da_viagem: future_end,
        confidence: 'medium',
        evidence: 'Datas inferidas pelo contexto da conversa',
        interests: ['Trancoso']
      }

      outcome = described_class.new(conversation, allow_existing_dates: true).apply(result)

      expect(outcome[:status]).to eq(:suggested)
      expect(contact.reload.custom_attributes).not_to include('data_de_chegada')
      pending = Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)
      expect(pending).to include(
        'status' => 'suggestion',
        'source' => 'auto_suggestion',
        'conflict' => false,
        'confidence' => 'medium',
        'extracted' => { 'data_de_chegada' => future_start, 'fim_da_viagem' => future_end }
      )
    end

    it 'skips medium-confidence dates when contact already has future dates or extracted dates are in the past' do
      existing_start = (Date.current + 15.days).iso8601
      contact.update!(custom_attributes: { 'data_de_chegada' => "#{existing_start}T12:00:00.000Z" })
      medium_future = {
        data_de_chegada: (Date.current + 30.days).iso8601,
        fim_da_viagem: nil,
        confidence: 'medium',
        evidence: 'Inferência'
      }
      expect(described_class.new(conversation, allow_existing_dates: true).apply(medium_future)).to eq(status: :skipped)

      contact.update!(custom_attributes: {})
      medium_past = {
        data_de_chegada: (Date.current - 10.days).iso8601,
        fim_da_viagem: (Date.current - 5.days).iso8601,
        confidence: 'medium',
        evidence: 'Viagem passada'
      }
      expect(described_class.new(conversation, allow_existing_dates: true).apply(medium_past)).to eq(status: :skipped)
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end

    it 'skips low-confidence results and WhatsApp group conversations' do
      low_result = { data_de_chegada: '2027-01-06', fim_da_viagem: '2027-01-13', confidence: 'low' }
      expect(described_class.new(conversation).apply(low_result)).to eq(status: :skipped)

      group_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: inbox, source_id: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_ci.contact, contact_inbox: group_ci)
      high_result = { data_de_chegada: '2027-01-06', fim_da_viagem: '2027-01-13', confidence: 'high' }
      medium_result = { data_de_chegada: (Date.current + 30.days).iso8601, fim_da_viagem: nil, confidence: 'medium' }
      expect(described_class.new(group_conv).apply(high_result)).to eq(status: :skipped)
      expect(described_class.new(group_conv).apply(medium_result)).to eq(status: :skipped)
    end
  end
end
