class RecurringScheduledMessages::RecurrenceCalculatorService
  DEFAULT_TIMEZONE = 'UTC'.freeze
  MAX_WEEKLY_DAY = 6

  def self.parse_integer(value)
    return value if value.is_a?(Integer)
    return Integer(value, 10, exception: false) if value.is_a?(String)

    nil
  end

  def initialize(recurrence_rule:, last_date:, timezone: DEFAULT_TIMEZONE)
    @rule = (recurrence_rule || {}).with_indifferent_access
    @timezone = ScheduledMessages::TimezoneResolver.resolve(timezone: timezone)
    @last_date = parse_last_date(last_date)
  end

  def next_occurrence
    return nil if @last_date.blank?

    target_date = case @rule[:frequency].to_s
                  when 'daily' then next_daily_date
                  when 'weekly' then next_weekly_date
                  when 'monthly' then next_monthly_date
                  when 'yearly' then next_yearly_date
                  end
    return nil if target_date.blank?

    build_time_on_date(target_date)
  end

  private

  def parse_last_date(value)
    return nil if value.blank?

    ScheduledMessages::TimezoneResolver.parse(value, timezone: @timezone.name) || value.in_time_zone(@timezone)
  end

  def interval
    value = @rule[:interval].to_i
    value.positive? ? value : 1
  end

  def next_daily_date
    @last_date.to_date + interval.days
  end

  def next_weekly_date
    week_days = normalized_week_days
    current_date = @last_date.to_date
    current_wday = current_date.wday
    next_in_week = week_days.find { |day| day > current_wday }
    return current_date + (next_in_week - current_wday).days if next_in_week

    week_start = current_date - current_wday.days
    next_week_start = week_start + (interval * 7).days
    next_week_start + week_days.first.days
  end

  def normalized_week_days
    days = Array(@rule[:week_days]).filter_map do |day|
      parsed = self.class.parse_integer(day)
      parsed if parsed&.between?(0, MAX_WEEKLY_DAY)
    end.uniq.sort
    days.presence || [@last_date.wday]
  end

  def next_monthly_date
    base_month = @last_date.to_date.beginning_of_month >> interval
    return monthly_by_weekday(base_month) if @rule[:monthly_type].to_s == 'day_of_week'

    monthly_by_day_of_month(base_month)
  end

  def monthly_by_day_of_month(base_month)
    desired_day = (@rule[:day_of_month].presence || @last_date.day).to_i.clamp(1, 31)
    clamped_day = [desired_day, base_month.end_of_month.day].min
    Date.new(base_month.year, base_month.month, clamped_day)
  end

  def monthly_by_weekday(base_month)
    weekday = resolved_monthly_weekday
    week_index = resolved_monthly_week
    return last_weekday_in_month(base_month, weekday) if week_index == -1

    nth_weekday_in_month(base_month, weekday, week_index)
  end

  def resolved_monthly_weekday
    raw = @rule[:monthly_weekday]
    parsed = raw.nil? ? @last_date.wday : self.class.parse_integer(raw)
    (parsed || @last_date.wday) % 7
  end

  def resolved_monthly_week
    raw = self.class.parse_integer(@rule[:monthly_week])
    return -1 if raw == -1
    return raw if raw&.between?(1, 5)

    ((@last_date.day - 1) / 7) + 1
  end

  def last_weekday_in_month(base_month, weekday)
    month_end = base_month.end_of_month
    offset = (month_end.wday - weekday) % 7
    month_end - offset.days
  end

  def nth_weekday_in_month(base_month, weekday, week_index)
    month_start = base_month.beginning_of_month
    month_end = base_month.end_of_month
    offset = (weekday - month_start.wday) % 7
    candidate = month_start + offset.days + ((week_index - 1) * 7).days
    candidate -= 7.days while candidate > month_end
    candidate
  end

  def next_yearly_date
    target_year = @last_date.year + interval
    target_month = @last_date.month
    max_day = Time.days_in_month(target_month, target_year)
    target_day = [@last_date.day, max_day].min
    Date.new(target_year, target_month, target_day)
  end

  def build_time_on_date(date)
    @timezone.local(date.year, date.month, date.day, @last_date.hour, @last_date.min, @last_date.sec)
  end
end
