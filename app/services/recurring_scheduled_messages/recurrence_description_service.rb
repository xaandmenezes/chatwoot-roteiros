class RecurringScheduledMessages::RecurrenceDescriptionService
  WEEK_ORDINALS = {
    1 => 'first',
    2 => 'second',
    3 => 'third',
    4 => 'fourth',
    5 => 'fifth',
    -1 => 'last'
  }.freeze

  def initialize(recurrence_rule:, locale: I18n.locale)
    @rule = (recurrence_rule || {}).with_indifferent_access
    @locale = resolve_locale(locale)
  end

  def generate
    return '' if @rule.blank? || @rule[:frequency].blank?

    I18n.with_locale(@locale) do
      [frequency_description, end_description].compact_blank.join(', ')
    end
  end

  private

  def resolve_locale(locale)
    candidate = locale.to_s.tr('-', '_')
    available = I18n.available_locales.map(&:to_s)
    return candidate.to_sym if available.include?(candidate)

    short = candidate.split('_').first
    return short.to_sym if available.include?(short)

    I18n.default_locale
  end

  def interval
    value = @rule[:interval].to_i
    value.positive? ? value : 1
  end

  def frequency_description
    case @rule[:frequency].to_s
    when 'daily' then daily_description
    when 'weekly' then weekly_description
    when 'monthly' then monthly_description
    when 'yearly' then yearly_description
    else ''
    end
  end

  def daily_description
    return translate('daily_singular', default: 'Every day') if interval == 1

    translate('daily_plural', count: interval, default: "Every #{interval} days")
  end

  def weekly_description
    days = formatted_week_days
    return weekly_without_days if days.blank?
    return translate('weekly_with_days', days: days, default: "Every week on #{days}") if interval == 1

    translate('weekly_plural_with_days', count: interval, days: days, default: "Every #{interval} weeks on #{days}")
  end

  def weekly_without_days
    return translate('weekly_singular', default: 'Every week') if interval == 1

    translate('weekly_plural', count: interval, default: "Every #{interval} weeks")
  end

  def monthly_description
    if @rule[:monthly_type].to_s == 'day_of_week'
      week = week_label(@rule[:monthly_week].to_i)
      weekday = weekday_name(@rule[:monthly_weekday].to_i)
      default_text = interval == 1 ? "Every month on the #{week} #{weekday}" : "Every #{interval} months on the #{week} #{weekday}"
      return translate('monthly_day_of_week', count: interval, week: week, weekday: weekday, default: default_text)
    end

    return translate('monthly_singular', default: 'Every month') if interval == 1

    translate('monthly_plural', count: interval, default: "Every #{interval} months")
  end

  def yearly_description
    return translate('yearly_singular', default: 'Every year') if interval == 1

    translate('yearly_plural', count: interval, default: "Every #{interval} years")
  end

  def end_description
    case @rule[:end_type].to_s
    when 'after_count'
      count = @rule[:end_count].to_i
      return nil unless count.positive?

      translate('end_after_count', count: count, default: "for #{count} occurrences")
    when 'on_date'
      return nil if @rule[:end_date].blank?

      translate('end_on_date', date: @rule[:end_date].to_s, default: "until #{@rule[:end_date]}")
    end
  end

  def formatted_week_days
    days = Array(@rule[:week_days]).filter_map { |d| parse_integer(d) }.select { |d| d.between?(0, 6) }.uniq.sort
    days.map { |day| weekday_name(day) }.join(', ')
  end

  def parse_integer(value)
    RecurringScheduledMessages::RecurrenceCalculatorService.parse_integer(value)
  end

  def weekday_name(day)
    fallback = Date::DAYNAMES[day % 7]
    translate("weekdays.#{day % 7}", default: fallback)
  end

  def week_label(week)
    fallback = WEEK_ORDINALS.fetch(week, WEEK_ORDINALS[1])
    translate("week_ordinals.#{week}", default: fallback)
  end

  def translate(key, **)
    I18n.t("recurring_scheduled_messages.description.#{key}", **)
  end
end
