class Psr::AgentInactivityPolicy
  DEFAULT_THRESHOLD_SECONDS = 3600

  class << self
    def enabled?
      ENV.fetch('PSR_AGENT_INACTIVITY_ENABLED', 'true').to_s.downcase != 'false'
    end

    def threshold_seconds
      configured = Integer(ENV.fetch('PSR_AGENT_INACTIVITY_SECONDS', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_THRESHOLD_SECONDS
    end

    def enforced?(now: Time.current)
      enabled? && Psr::BusinessHours.in_window?(now)
    end

    def idle?(idle_seconds:, now: Time.current)
      return false unless enforced?(now: now)
      return false if idle_seconds.nil?

      idle_seconds >= threshold_seconds
    end

    def parse_idle_seconds(data)
      return nil unless data.is_a?(Hash)

      raw = data['idle_seconds'] || data[:idle_seconds]
      value = Integer(raw.to_s, 10, exception: false)
      value if value && value >= 0
    end
  end
end
