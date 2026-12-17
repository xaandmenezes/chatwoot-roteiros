require 'rails_helper'

RSpec.describe Psr::AgentInactivityPolicy do
  let(:tz) { ActiveSupport::TimeZone['America/Bahia'] }

  describe '.idle?' do
    it 'marks agent idle after 1 hour without interaction inside 08:00-20:00' do
      now = tz.local(2026, 12, 16, 14, 0, 0)

      expect(described_class.idle?(idle_seconds: 3599, now: now)).to be(false)
      expect(described_class.idle?(idle_seconds: 3600, now: now)).to be(true)
    end

    it 'does not enforce mandatory inactivity outside 08:00-20:00 (PJ free access)' do
      now = tz.local(2026, 12, 16, 22, 30, 0)

      expect(described_class.idle?(idle_seconds: 7200, now: now)).to be(false)
    end
  end

  describe '.parse_idle_seconds' do
    it 'parses valid non-negative integers and ignores invalid input' do
      expect(described_class.parse_idle_seconds({ 'idle_seconds' => 3600 })).to eq(3600)
      expect(described_class.parse_idle_seconds({ 'idle_seconds' => -5 })).to be_nil
      expect(described_class.parse_idle_seconds(nil)).to be_nil
    end
  end
end
