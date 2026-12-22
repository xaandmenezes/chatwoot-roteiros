class Psr::NewLeadRoutingPolicy
  DEFAULT_MAX_MESSAGES = 4
  DEFAULT_MAX_AGE_DAYS = 3
  REAL_MESSAGE_TYPES = [
    Message.message_types[:incoming],
    Message.message_types[:outgoing]
  ].freeze

  class << self
    def preferred_agent_email
      ENV.fetch('PSR_NEW_LEADS_ONLY_AGENT_EMAIL', '').strip.downcase.presence
    end

    def preferred_agent_id
      Integer(ENV.fetch('PSR_NEW_LEADS_ONLY_AGENT_ID', nil).to_s, 10, exception: false)
    end

    def active?
      preferred_agent_email.present? || preferred_agent_id.present?
    end

    def max_messages
      configured = Integer(ENV.fetch('PSR_NEW_LEAD_MAX_MESSAGES', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_MAX_MESSAGES
    end

    def max_age_days
      configured = Integer(ENV.fetch('PSR_NEW_LEAD_MAX_AGE_DAYS', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_MAX_AGE_DAYS
    end

    def matches_preferred_agent?(user)
      return false if user.blank?
      return true if preferred_agent_id.present? && user.id == preferred_agent_id

      preferred_agent_email.present? && user.email.to_s.strip.downcase == preferred_agent_email
    end

    def preferred_agent(candidates)
      member = Array(candidates).find { |candidate| matches_preferred_agent?(extract_user(candidate)) }
      extract_user(member)
    end

    def exclude_preferred_agent(candidates)
      return Array(candidates) unless active?

      Array(candidates).reject { |candidate| matches_preferred_agent?(extract_user(candidate)) }
    end

    def filter_new_leads(scope, max_messages_limit: max_messages, max_age_days_limit: max_age_days)
      cutoff = max_age_days_limit.days.ago
      scope
        .where('conversations.created_at >= ?', cutoff)
        .where(
          'NOT EXISTS (SELECT 1 FROM messages m WHERE m.conversation_id = conversations.id ' \
          'AND m.message_type = ? AND m.private = FALSE AND m.sender_type = ?)',
          Message.message_types[:outgoing], 'User'
        )
        .where(
          '(SELECT COUNT(*) FROM messages m WHERE m.conversation_id = conversations.id ' \
          'AND m.message_type IN (?) AND m.private = FALSE) < ?',
          REAL_MESSAGE_TYPES, max_messages_limit
        )
    end

    private

    def extract_user(candidate)
      return candidate if candidate.is_a?(User)

      candidate.respond_to?(:user) ? candidate.user : nil
    end
  end
end
