require 'rails_helper'

RSpec.describe Psr::BusinessHours do
  let(:tz) { ActiveSupport::TimeZone['America/Bahia'] }

  describe '.in_window?' do
    it 'returns true between 08:00 and 19:59 America/Bahia' do
      expect(described_class.in_window?(tz.local(2026, 12, 16, 8, 0, 0))).to be(true)
      expect(described_class.in_window?(tz.local(2026, 12, 16, 19, 59, 59))).to be(true)
    end

    it 'returns false before 08:00 and from 20:00 onwards' do
      expect(described_class.in_window?(tz.local(2026, 12, 16, 5, 0, 0))).to be(false)
      expect(described_class.in_window?(tz.local(2026, 12, 16, 7, 59, 59))).to be(false)
      expect(described_class.in_window?(tz.local(2026, 12, 16, 20, 0, 0))).to be(false)
    end
  end

  describe '.elapsed_seconds' do
    it 'counts only time inside 08:00-20:00 across overnight boundaries' do
      from_time = tz.local(2026, 12, 16, 19, 0, 0)
      to_time = tz.local(2026, 12, 17, 10, 0, 0)

      expect(described_class.elapsed_seconds(from_time, to_time)).to eq(3.hours.to_i)
    end

    it 'starts counting at 08:00 for leads assigned at 05:00' do
      from_time = tz.local(2026, 12, 16, 5, 0, 0)
      to_time = tz.local(2026, 12, 16, 11, 0, 0)

      expect(described_class.sla_breached?(since: from_time, threshold_hours: 3, now: to_time)).to be(true)
      expect(described_class.sla_breached?(since: from_time, threshold_hours: 3, now: tz.local(2026, 12, 16, 10, 59, 0))).to be(false)
    end
  end
end
