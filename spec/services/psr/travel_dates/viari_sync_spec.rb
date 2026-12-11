require 'rails_helper'

RSpec.describe Psr::TravelDates::ViariSync do
  let(:account) { create(:account) }
  let(:contact) { create(:contact, account: account) }

  describe '.prefill_dates' do
    it 'formats contact travel dates as YYYY-MM-DD when present and returns empty hash when absent' do
      expect(described_class.prefill_dates(contact)).to eq({})

      contact.update!(custom_attributes: {
                        'data_de_chegada' => '2026-12-24T12:00:00.000Z',
                        'fim_da_viagem' => '2026-12-31T03:00:00.000Z'
                      })

      expect(described_class.prefill_dates(contact)).to eq(
        'dataChegada' => '2026-12-24',
        'dataPartida' => '2026-12-31'
      )
    end
  end

  describe '.sync_from_payload' do
    it 'syncs dates from cliente_detalhe nested cliente payload into Chatwoot noon UTC format' do
      result = described_class.sync_from_payload(
        contact: contact,
        payload: { 'cliente' => { 'id' => 'c-1', 'dataChegada' => '2027-01-10', 'dataPartida' => '2027-01-17' } }
      )

      contact.reload
      expect(result[:status]).to eq(:updated)
      expect(contact.custom_attributes['data_de_chegada']).to eq('2027-01-10T12:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to eq('2027-01-17T12:00:00.000Z')
      expect(contact.additional_attributes.dig(Psr::TravelDates::ContactUpdater::META_KEY, 'source')).to eq('viari')
    end

    it 'syncs dates from orcamento_criar periodoInicio and periodoFim fields' do
      result = described_class.sync_from_payload(
        contact: contact,
        payload: { 'periodoInicio' => '2027-02-05', 'periodoFim' => '2027-02-12' }
      )

      expect(result[:status]).to eq(:updated)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-02-05T12:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to eq('2027-02-12T12:00:00.000Z')
    end

    it 'upgrades previously AI-only dates but never overwrites manually edited dates' do
      Psr::TravelDates::ContactUpdater.new(contact).update(
        dates: { data_de_chegada: '2027-03-01', fim_da_viagem: '2027-03-08' },
        source: 'ai'
      )

      upgraded = described_class.sync_from_payload(
        contact: contact,
        payload: { 'dataChegada' => '2027-03-02', 'dataPartida' => '2027-03-09' }
      )
      expect(upgraded[:status]).to eq(:updated)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-03-02T12:00:00.000Z')

      contact.update!(custom_attributes: contact.custom_attributes.merge('data_de_chegada' => '2027-03-04T03:00:00.000Z'))
      blocked = described_class.sync_from_payload(
        contact: contact,
        payload: { 'dataChegada' => '2027-03-05' }
      )
      expect(blocked[:status]).to eq(:conflict)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-03-04T03:00:00.000Z')
    end

    it 'returns nil when payload contains no valid dates' do
      expect(described_class.sync_from_payload(contact: contact, payload: { 'cliente' => { 'nome' => 'Maria' } })).to be_nil
    end
  end
end
