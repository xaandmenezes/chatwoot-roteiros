require 'rails_helper'

RSpec.describe Psr::TravelDates::DateNormalizer do
  describe '.parse' do
    it 'parses canonical YYYY-MM-DD and ISO datetime strings into Date' do
      expect(described_class.parse('2026-12-24')).to eq(Date.new(2026, 12, 24))
      expect(described_class.parse('2026-12-24T12:00:00.000Z')).to eq(Date.new(2026, 12, 24))
      expect(described_class.parse('2026-12-24T00:00:00.000Z')).to eq(Date.new(2026, 12, 24))
      expect(described_class.parse('2026-12-24T03:00:00.000Z')).to eq(Date.new(2026, 12, 24))
      expect(described_class.parse('2026-12-24T09:30:00-03:00')).to eq(Date.new(2026, 12, 24))
    end

    it 'accepts Date and Time objects' do
      expect(described_class.parse(Date.new(2027, 1, 10))).to eq(Date.new(2027, 1, 10))
      expect(described_class.parse(Time.utc(2027, 1, 10, 12, 0, 0))).to eq(Date.new(2027, 1, 10))
    end

    it 'returns nil for invalid, month-only, blank, or non-date values' do
      expect(described_class.parse(nil)).to be_nil
      expect(described_class.parse('')).to be_nil
      expect(described_class.parse('2026-12')).to be_nil
      expect(described_class.parse('2026-02-30')).to be_nil
      expect(described_class.parse('2026-12-24T25:00:00Z')).to be_nil
      expect(described_class.parse('em janeiro')).to be_nil
      expect(described_class.parse(12_345)).to be_nil
    end
  end

  describe '.format_chatwoot and .format_viari' do
    it 'formats dates as noon UTC for Chatwoot and YYYY-MM-DD for Viari' do
      expect(described_class.format_chatwoot('2026-12-24')).to eq('2026-12-24T12:00:00.000Z')
      expect(described_class.format_chatwoot('2026-12-24T03:00:00.000Z')).to eq('2026-12-24T12:00:00.000Z')
      expect(described_class.format_viari('2026-12-24T12:00:00.000Z')).to eq('2026-12-24')
      expect(described_class.format_chatwoot('invalid')).to be_nil
      expect(described_class.format_viari('invalid')).to be_nil
    end
  end

  describe '.normalize_pair and .coherent_pair?' do
    it 'accepts coherent ranges, same-day trips, and single-sided dates' do
      expect(described_class.normalize_pair(data_de_chegada: '2026-12-24', fim_da_viagem: '2026-12-31')).to eq(
        data_de_chegada: Date.new(2026, 12, 24),
        fim_da_viagem: Date.new(2026, 12, 31),
        coherent: true
      )
      expect(described_class.coherent_pair?('2026-12-24', '2026-12-24')).to be(true)
      expect(described_class.coherent_pair?('2026-12-24', nil)).to be(true)
    end

    it 'drops incoherent ranges when fim_da_viagem precedes data_de_chegada' do
      expect(described_class.coherent_pair?('2026-12-31', '2026-12-24')).to be(false)
      expect(described_class.normalize_pair(data_de_chegada: '2026-12-31', fim_da_viagem: '2026-12-24')).to eq(
        data_de_chegada: nil,
        fim_da_viagem: nil,
        coherent: false
      )
    end
  end

  describe '.contact_dates and .dates_present?' do
    let(:account) { create(:account) }

    it 'reads normalized ISO dates from contact custom_attributes' do
      contact = create(:contact, account: account, custom_attributes: {
                         'data_de_chegada' => '2026-12-24T12:00:00.000Z',
                         'fim_da_viagem' => '2026-12-31T03:00:00.000Z'
                       })

      expect(described_class.contact_dates(contact)).to eq(
        'data_de_chegada' => '2026-12-24',
        'fim_da_viagem' => '2026-12-31'
      )
      expect(described_class.dates_present?(contact)).to be(true)
    end

    it 'returns false for dates_present? when only one date is filled' do
      contact = create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2026-12-24' })

      expect(described_class.dates_present?(contact)).to be(false)
    end
  end
end
