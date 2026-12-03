require 'rails_helper'

RSpec.describe ScheduledMessages::TimezoneResolver do
  let(:account) { create(:account, reporting_timezone: 'America/Sao_Paulo') }
  let(:inbox) { create(:inbox, account: account, timezone: 'America/New_York') }

  describe '.resolve' do
    it 'prioritizes account reporting_timezone over inbox timezone and UTC' do
      zone = described_class.resolve(account: account, inbox: inbox)
      expect(zone.tzinfo.name).to eq('America/Sao_Paulo')
    end

    it 'falls back to inbox timezone when account reporting_timezone is blank' do
      account.update!(reporting_timezone: nil)
      zone = described_class.resolve(account: account, inbox: inbox)
      expect(zone.tzinfo.name).to eq('America/New_York')
    end

    it 'falls back to UTC when both account and inbox lack a valid timezone' do
      account.update!(reporting_timezone: nil)
      zone = described_class.resolve(account: account, inbox: nil)
      expect(zone.name).to eq('UTC')
    end

    it 'resolves Rails named timezones to their ActiveSupport::TimeZone' do
      account.update!(reporting_timezone: 'Pacific Time (US & Canada)')
      expect(described_class.timezone_name(account: account, inbox: inbox)).to eq('America/Los_Angeles')
    end
  end

  describe '.parse' do
    it 'parses integer and string Unix timestamps into account timezone' do
      timestamp = Time.utc(2026, 12, 3, 15, 0, 0).to_i

      from_int = described_class.parse(timestamp, account: account)
      from_str = described_class.parse(timestamp.to_s, account: account)

      expect(from_int.zone).to eq('-03')
      expect(from_int.hour).to eq(12)
      expect(from_str).to eq(from_int)
    end

    it 'converts ISO8601 strings with explicit offset into account timezone' do
      parsed = described_class.parse('2026-12-03T18:00:00Z', account: account)

      expect(parsed).to be_a(ActiveSupport::TimeWithZone)
      expect(parsed.time_zone.tzinfo.name).to eq('America/Sao_Paulo')
      expect(parsed.hour).to eq(15)
    end

    it 'interprets wall-clock timestamps without offset in the account timezone' do
      parsed_space = described_class.parse('2026-12-03 14:30', account: account)
      parsed_iso = described_class.parse('2026-12-03T14:30', account: account)

      expect(parsed_space.utc).to eq(Time.utc(2026, 12, 3, 17, 30, 0))
      expect(parsed_iso).to eq(parsed_space)
    end

    it 'returns nil for blank or invalid dates' do
      expect(described_class.parse(nil, account: account)).to be_nil
      expect(described_class.parse('', account: account)).to be_nil
      expect(described_class.parse('not-a-date', account: account)).to be_nil
      expect(described_class.parse('2026-02-30T10:00', account: account)).to be_nil
    end
  end

  describe '.format_iso' do
    it 'formats time in account timezone as ISO8601' do
      time = Time.utc(2026, 12, 3, 15, 0, 0)
      expect(described_class.format_iso(time, account: account)).to eq('2026-12-03T12:00:00-03:00')
      expect(described_class.format_iso(nil, account: account)).to be_nil
    end
  end
end
