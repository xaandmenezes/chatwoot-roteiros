class Psr::BusinessHours
  DEFAULT_TIME_ZONE = 'America/Bahia'.freeze
  DEFAULT_START_HOUR = 8
  DEFAULT_END_HOUR = 20

  class << self
    def time_zone
      name = ENV.fetch('PSR_BUSINESS_HOURS_TIMEZONE', DEFAULT_TIME_ZONE).to_s.strip
      ActiveSupport::TimeZone[name] || ActiveSupport::TimeZone[DEFAULT_TIME_ZONE]
    end

    def start_hour
      parse_hour(ENV.fetch('PSR_BUSINESS_HOURS_START_HOUR', nil), DEFAULT_START_HOUR, 0..23)
    end

    def end_hour
      parsed = parse_hour(ENV.fetch('PSR_BUSINESS_HOURS_END_HOUR', nil), DEFAULT_END_HOUR, 1..24)
      parsed > start_hour ? parsed : DEFAULT_END_HOUR
    end

    def in_window?(time = Time.current)
      local = time.in_time_zone(time_zone)
      window_start, window_end = day_bounds(local)
      local >= window_start && local < window_end
    end

    def elapsed_seconds(from_time, to_time = Time.current)
      return 0 if from_time.blank? || to_time.blank?

      start_local = from_time.in_time_zone(time_zone)
      end_local = to_time.in_time_zone(time_zone)
      return 0 if end_local <= start_local

      sum_window_seconds(start_local, end_local)
    end

    def elapsed_hours(from_time, to_time = Time.current)
      elapsed_seconds(from_time, to_time) / 3600.0
    end

    def sla_breached?(since:, threshold_hours:, now: Time.current)
      elapsed_seconds(since, now) >= (threshold_hours.to_f * 3600)
    end

    private

    def sum_window_seconds(start_local, end_local)
      total = 0.0
      cursor_date = start_local.to_date
      final_date = end_local.to_date

      while cursor_date <= final_date
        total += day_overlap_seconds(cursor_date, start_local, end_local)
        cursor_date += 1.day
      end

      total.round
    end

    def day_overlap_seconds(date, start_local, end_local)
      window_start, window_end = day_bounds(time_zone.local(date.year, date.month, date.day))
      effective_start = [start_local, window_start].max
      effective_end = [end_local, window_end].min
      return 0.0 if effective_end <= effective_start

      effective_end - effective_start
    end

    def day_bounds(local_time)
      beginning = local_time.beginning_of_day
      [beginning + start_hour.hours, beginning + end_hour.hours]
    end

    def parse_hour(raw, fallback, range)
      value = Integer(raw.to_s, 10, exception: false)
      value && range.cover?(value) ? value : fallback
    end
  end
end
