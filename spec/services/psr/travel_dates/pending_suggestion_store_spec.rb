require 'rails_helper'

RSpec.describe Psr::TravelDates::PendingSuggestionStore do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) do
    create(
      :contact,
      account: account,
      custom_attributes: {
        'data_de_chegada' => '2027-01-01T12:00:00.000Z',
        'fim_da_viagem' => '2027-01-06T12:00:00.000Z'
      }
    )
  end
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, additional_attributes: { 'tag' => 'vip' }) }

  describe '.save! and .fetch' do
    it 'persists a normalized pending reschedule suggestion while preserving other additional_attributes' do
      extraction = {
        data_de_chegada: '2027-02-10',
        fim_da_viagem: '2027-02-15',
        confidence: 'high',
        evidence: 'Cliente remarcou para 10/02 a 15/02',
        interests: ['Trancoso']
      }
      update_result = {
        status: :conflict,
        conflicts: { 'data_de_chegada' => { existing: '2027-01-01', incoming: '2027-02-10' } },
        existing: { 'data_de_chegada' => '2027-01-01', 'fim_da_viagem' => '2027-01-06' }
      }

      saved = described_class.save!(conversation, extraction: extraction, update_result: update_result)
      fetched = described_class.fetch(conversation.reload)

      expect(fetched).to eq(saved)
      expect(conversation.additional_attributes['tag']).to eq('vip')
      expect(fetched).to include(
        'status' => 'suggestion',
        'source' => 'auto_reschedule',
        'conflict' => true,
        'incoherent_with_existing' => false,
        'conflicts' => { 'data_de_chegada' => { 'existing' => '2027-01-01', 'incoming' => '2027-02-10' } },
        'extracted' => { 'data_de_chegada' => '2027-02-10', 'fim_da_viagem' => '2027-02-15' },
        'existing' => { 'data_de_chegada' => '2027-01-01', 'fim_da_viagem' => '2027-01-06' },
        'confidence' => 'high',
        'evidence' => 'Cliente remarcou para 10/02 a 15/02',
        'interests' => ['Trancoso']
      )
      expect(fetched['created_at']).to be_present
    end

    it 'marks incoherent_with_existing when update_result is invalid due to incoherent_dates' do
      extraction = {
        data_de_chegada: nil,
        fim_da_viagem: '2026-12-20',
        confidence: 'high',
        evidence: 'Volta 20/12',
        interests: []
      }
      update_result = {
        status: :invalid,
        reason: :incoherent_dates,
        existing: { 'data_de_chegada' => '2027-01-01', 'fim_da_viagem' => nil }
      }

      saved = described_class.save!(conversation, extraction: extraction, update_result: update_result)

      expect(saved).to include(
        'incoherent_with_existing' => true,
        'conflicts' => {},
        'extracted' => { 'data_de_chegada' => nil, 'fim_da_viagem' => '2026-12-20' }
      )
    end

    it 'supports non-conflicting auto_suggestion payloads for medium-confidence dates' do
      extraction = {
        data_de_chegada: '2027-03-10',
        fim_da_viagem: nil,
        confidence: 'medium',
        evidence: 'Cliente citou chegada aproximada em 10/03',
        interests: ['Arraial']
      }

      saved = described_class.save!(
        conversation,
        extraction: extraction,
        source: described_class::AUTO_SUGGESTION_SOURCE,
        conflict: false
      )

      expect(saved).to include(
        'status' => 'suggestion',
        'source' => 'auto_suggestion',
        'conflict' => false,
        'incoherent_with_existing' => false,
        'conflicts' => {},
        'extracted' => { 'data_de_chegada' => '2027-03-10', 'fim_da_viagem' => nil },
        'confidence' => 'medium'
      )
    end
  end

  describe '.clear!' do
    it 'removes the stored pending suggestion and returns false when none is present' do
      conversation.update!(
        additional_attributes: {
          'tag' => 'vip',
          described_class::ATTR_KEY => { 'status' => 'suggestion' }
        }
      )

      expect(described_class.clear!(conversation)).to be(true)
      expect(described_class.fetch(conversation.reload)).to be_nil
      expect(conversation.additional_attributes).to eq('tag' => 'vip')

      expect(described_class.clear!(conversation)).to be(false)
    end
  end
end
