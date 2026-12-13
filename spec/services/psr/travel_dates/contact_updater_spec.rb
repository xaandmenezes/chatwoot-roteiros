require 'rails_helper'

RSpec.describe Psr::TravelDates::ContactUpdater do
  let(:account) { create(:account) }
  let(:contact) do
    create(
      :contact,
      account: account,
      custom_attributes: { 'hotel' => 'Praia Resort' },
      additional_attributes: { 'city' => 'Salvador' }
    )
  end

  describe '#update' do
    it 'writes noon UTC dates, preserves other custom_attributes, and stores metadata only in additional_attributes' do
      result = described_class.new(contact).update(
        dates: { data_de_chegada: '2026-12-24', fim_da_viagem: '2026-12-31' },
        source: 'ai',
        evidence: 'Cliente disse: chego 24/12 e volto 31/12',
        interests: %w[Trancoso Casal]
      )

      contact.reload
      expect(result[:status]).to eq(:updated)
      expect(contact.custom_attributes).to eq(
        'hotel' => 'Praia Resort',
        'data_de_chegada' => '2026-12-24T12:00:00.000Z',
        'fim_da_viagem' => '2026-12-31T12:00:00.000Z'
      )
      expect(contact.custom_attributes).not_to have_key(described_class::META_KEY)
      expect(contact.additional_attributes['city']).to eq('Salvador')
      expect(contact.additional_attributes[described_class::META_KEY]).to include(
        'source' => 'ai',
        'recorded_dates' => { 'data_de_chegada' => '2026-12-24', 'fim_da_viagem' => '2026-12-31' },
        'evidence' => 'Cliente disse: chego 24/12 e volto 31/12',
        'interests' => %w[Trancoso Casal]
      )
    end

    it 'returns conflict without overwriting when AI proposes different dates over existing values' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T03:00:00.000Z' })

      result = described_class.new(contact).update(
        dates: { data_de_chegada: '2026-12-26', fim_da_viagem: '2026-12-31' },
        source: 'ai',
        force: false
      )

      expect(result[:status]).to eq(:conflict)
      expect(result[:conflicts]).to eq('data_de_chegada' => { existing: '2026-12-24', incoming: '2026-12-26' })
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-24T03:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to be_nil
    end

    it 'allows Viari to upgrade previously AI-only dates when not manually edited' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2026-12-24', fim_da_viagem: '2026-12-31' }, source: 'ai')

      result = updater.update(dates: { data_de_chegada: '2026-12-25', fim_da_viagem: '2027-01-02' }, source: 'viari')

      contact.reload
      expect(result[:status]).to eq(:updated)
      expect(contact.custom_attributes['data_de_chegada']).to eq('2026-12-25T12:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to eq('2027-01-02T12:00:00.000Z')
      expect(contact.additional_attributes.dig(described_class::META_KEY, 'source')).to eq('viari')
    end

    it 'detects manual edits via recorded_dates drift and blocks Viari overwrite when force is false' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2026-12-24', fim_da_viagem: '2026-12-31' }, source: 'ai')

      contact.update!(custom_attributes: contact.custom_attributes.merge('data_de_chegada' => '2026-12-26T03:00:00.000Z'))

      result = updater.update(dates: { data_de_chegada: '2026-12-25', fim_da_viagem: '2027-01-01' }, source: 'viari', force: false)

      expect(result[:status]).to eq(:conflict)
      expect(result[:conflicts]).to have_key('data_de_chegada')
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-26T03:00:00.000Z')
    end

    it 'protects a pre-existing manual arrival date even after AI fills an empty departure date' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T03:00:00.000Z' })
      updater = described_class.new(contact)
      updater.update(dates: { fim_da_viagem: '2026-12-31' }, source: 'ai')

      viari_result = updater.update(dates: { data_de_chegada: '2026-12-25' }, source: 'viari', force: false)

      expect(viari_result[:status]).to eq(:conflict)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-24T03:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to eq('2026-12-31T12:00:00.000Z')
    end

    it 'overwrites conflicting dates safely when force is true' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T03:00:00.000Z' })

      result = described_class.new(contact).update(
        dates: { data_de_chegada: '2026-12-28', fim_da_viagem: '2027-01-04' },
        source: 'manual',
        force: true
      )

      expect(result[:status]).to eq(:updated)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-28T12:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to eq('2027-01-04T12:00:00.000Z')
    end

    it 'returns unchanged when incoming dates match existing calendar days' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T03:00:00.000Z' })

      result = described_class.new(contact).update(dates: { data_de_chegada: '2026-12-24' }, source: 'ai')

      expect(result[:status]).to eq(:unchanged)
      expect(result[:applied]).to eq({})
    end

    it 'rejects incoherent date pairs and partial updates that invert the existing range' do
      incoherent = described_class.new(contact).update(
        dates: { data_de_chegada: '2026-12-31', fim_da_viagem: '2026-12-24' },
        source: 'ai'
      )
      expect(incoherent[:status]).to eq(:invalid)

      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T12:00:00.000Z' })
      inverted_partial = described_class.new(contact).update(dates: { fim_da_viagem: '2026-12-20' }, source: 'ai')
      expect(inverted_partial[:status]).to eq(:invalid)
      expect(inverted_partial[:reason]).to eq(:incoherent_dates)
      expect(contact.reload.custom_attributes['fim_da_viagem']).to be_nil
    end

    it 'clears the conflicting opposite saved date and metadata when force and clear_conflicting are true' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2026-12-24', fim_da_viagem: '2026-12-31' }, source: 'ai')

      result = updater.update(
        dates: { data_de_chegada: '2027-01-05' },
        source: 'manual',
        force: true,
        clear_conflicting: true,
        evidence: 'Nova viagem em janeiro'
      )

      contact.reload
      meta = contact.additional_attributes[described_class::META_KEY]
      expect(result[:status]).to eq(:updated)
      expect(contact.custom_attributes).to eq('hotel' => 'Praia Resort', 'data_de_chegada' => '2027-01-05T12:00:00.000Z')
      expect(meta['recorded_dates']).to eq('data_de_chegada' => '2027-01-05')
      expect(meta['field_sources']).to eq('data_de_chegada' => 'manual')
    end

    it 'clears an existing arrival date when a forced partial departure date precedes it with clear_conflicting' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2026-12-24' }, source: 'manual', force: true)

      result = updater.update(
        dates: { fim_da_viagem: '2026-12-20' },
        source: 'manual',
        force: true,
        clear_conflicting: true
      )

      contact.reload
      meta = contact.additional_attributes[described_class::META_KEY]
      expect(result[:status]).to eq(:updated)
      expect(contact.custom_attributes).to eq('hotel' => 'Praia Resort', 'fim_da_viagem' => '2026-12-20T12:00:00.000Z')
      expect(meta['recorded_dates']).to eq('fim_da_viagem' => '2026-12-20')
      expect(meta['field_sources']).to eq('fim_da_viagem' => 'manual')
    end

    it 'still rejects incoherent partial updates when clear_conflicting or force is false' do
      contact.update!(custom_attributes: { 'hotel' => 'Praia Resort', 'data_de_chegada' => '2026-12-24T12:00:00.000Z' })

      without_clear = described_class.new(contact).update(
        dates: { fim_da_viagem: '2026-12-20' },
        source: 'manual',
        force: true
      )
      without_force = described_class.new(contact).update(
        dates: { fim_da_viagem: '2026-12-20' },
        source: 'ai',
        force: false,
        clear_conflicting: true
      )

      expect(without_clear).to include(status: :invalid, reason: :incoherent_dates)
      expect(without_force).to include(status: :invalid, reason: :incoherent_dates)
      expect(contact.reload.custom_attributes).to eq('hotel' => 'Praia Resort', 'data_de_chegada' => '2026-12-24T12:00:00.000Z')
    end

    it 'allows AI to overwrite AI-only dates when override_ai is true' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2027-01-10', fim_da_viagem: '2027-01-15' }, source: 'ai')

      result = updater.update(
        dates: { data_de_chegada: '2027-02-10', fim_da_viagem: '2027-02-15' },
        source: 'ai',
        force: false,
        override_ai: true,
        evidence: 'Remarcado para fevereiro'
      )

      contact.reload
      expect(result[:status]).to eq(:updated)
      expect(contact.custom_attributes['data_de_chegada']).to eq('2027-02-10T12:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to eq('2027-02-15T12:00:00.000Z')
    end

    it 'still returns conflict when override_ai is true over manual or viari dates' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2027-01-10', fim_da_viagem: '2027-01-15' }, source: 'viari', force: true)

      result = updater.update(
        dates: { data_de_chegada: '2027-02-10', fim_da_viagem: '2027-02-15' },
        source: 'ai',
        force: false,
        override_ai: true
      )

      expect(result[:status]).to eq(:conflict)
      expect(result[:conflicts]).to have_key('data_de_chegada')
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-01-10T12:00:00.000Z')
    end

    it 'allows AI with override_ai and clear_conflicting to clear only AI-sourced opposite dates' do
      updater = described_class.new(contact)
      updater.update(dates: { data_de_chegada: '2027-01-10', fim_da_viagem: '2027-01-15' }, source: 'ai')

      ai_cleared = updater.update(
        dates: { data_de_chegada: '2027-02-01' },
        source: 'ai',
        force: false,
        override_ai: true,
        clear_conflicting: true
      )

      expect(ai_cleared[:status]).to eq(:updated)
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-02-01T12:00:00.000Z')
      expect(contact.custom_attributes['fim_da_viagem']).to be_nil

      updater.update(dates: { fim_da_viagem: '2027-02-10' }, source: 'manual', force: true)
      blocked_manual = updater.update(
        dates: { data_de_chegada: '2027-03-01' },
        source: 'ai',
        force: false,
        override_ai: true,
        clear_conflicting: true
      )

      expect(blocked_manual).to include(status: :invalid, reason: :incoherent_dates)
      expect(contact.reload.custom_attributes['fim_da_viagem']).to eq('2027-02-10T12:00:00.000Z')
    end
  end
end
