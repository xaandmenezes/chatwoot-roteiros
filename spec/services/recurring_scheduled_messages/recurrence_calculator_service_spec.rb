require 'rails_helper'

RSpec.describe RecurringScheduledMessages::RecurrenceCalculatorService do
  describe '#next_occurrence' do
    it 'calculates daily recurrence preserving wall-clock time across DST transitions' do
      tz = ActiveSupport::TimeZone['America/New_York']
      last_date = tz.local(2026, 3, 7, 10, 30, 0) # Day before US DST spring-forward

      result = described_class.new(
        recurrence_rule: { frequency: 'daily', interval: 1 },
        last_date: last_date,
        timezone: 'America/New_York'
      ).next_occurrence

      expect(result.hour).to eq(10)
      expect(result.min).to eq(30)
      expect(result.to_date).to eq(Date.new(2026, 3, 8))
      expect(result.formatted_offset).to eq('-04:00')
    end

    it 'calculates weekly recurrence with multiple weekdays and interval > 1' do
      tz = ActiveSupport::TimeZone['America/Sao_Paulo']
      monday = tz.local(2026, 12, 7, 9, 0, 0) # wday = 1 (Monday)
      rule = { frequency: 'weekly', interval: 2, week_days: [1, 3] }

      wednesday = described_class.new(recurrence_rule: rule, last_date: monday, timezone: 'America/Sao_Paulo').next_occurrence
      next_cycle_monday = described_class.new(recurrence_rule: rule, last_date: wednesday, timezone: 'America/Sao_Paulo').next_occurrence

      expect(wednesday.to_date).to eq(Date.new(2026, 12, 9))
      expect(next_cycle_monday.to_date).to eq(Date.new(2026, 12, 21))
      expect(next_cycle_monday.hour).to eq(9)
    end

    it 'calculates monthly day_of_month and clamps to the end of shorter months' do
      tz = ActiveSupport::TimeZone['UTC']
      jan31 = tz.local(2026, 1, 31, 14, 0, 0)

      feb_occurrence = described_class.new(
        recurrence_rule: { frequency: 'monthly', interval: 1, monthly_type: 'day_of_month', day_of_month: 31 },
        last_date: jan31,
        timezone: 'UTC'
      ).next_occurrence

      expect(feb_occurrence.to_date).to eq(Date.new(2026, 2, 28))
      expect(feb_occurrence.hour).to eq(14)
    end

    it 'calculates monthly day_of_week for nth and last weekdays' do
      tz = ActiveSupport::TimeZone['UTC']
      jan_first_mon = tz.local(2026, 1, 5, 11, 15, 0)

      second_tuesday = described_class.new(
        recurrence_rule: { frequency: 'monthly', interval: 1, monthly_type: 'day_of_week', monthly_week: 2, monthly_weekday: 2 },
        last_date: jan_first_mon,
        timezone: 'UTC'
      ).next_occurrence
      last_friday = described_class.new(
        recurrence_rule: { frequency: 'monthly', interval: 1, monthly_type: 'day_of_week', monthly_week: -1, monthly_weekday: 5 },
        last_date: jan_first_mon,
        timezone: 'UTC'
      ).next_occurrence

      expect(second_tuesday.to_date).to eq(Date.new(2026, 2, 10))
      expect(last_friday.to_date).to eq(Date.new(2026, 2, 27))
    end

    it 'handles yearly recurrence from leap day Feb 29 into non-leap year' do
      tz = ActiveSupport::TimeZone['UTC']
      leap_day = tz.local(2024, 2, 29, 8, 45, 0)

      next_year = described_class.new(
        recurrence_rule: { frequency: 'yearly', interval: 1 },
        last_date: leap_day,
        timezone: 'UTC'
      ).next_occurrence

      expect(next_year.to_date).to eq(Date.new(2025, 2, 28))
      expect(next_year.hour).to eq(8)
      expect(next_year.min).to eq(45)
    end
  end
end
