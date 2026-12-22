class Psr::NewLeadRoutingPolicy
  DEFAULT_MAX_MESSAGES = 4
  DEFAULT_MAX_AGE_DAYS = 3
  REAL_MESSAGE_TYPES = [
    Message.message_types[:incoming],
    Message.message_types[:outgoing]
  ].freeze

  class << self
    def max_messages
      configured = Integer(ENV.fetch('PSR_NEW_LEAD_MAX_MESSAGES', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_MAX_MESSAGES
    end

    def max_age_days
      configured = Integer(ENV.fetch('PSR_NEW_LEAD_MAX_AGE_DAYS', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_MAX_AGE_DAYS
    end

    def new_lead?(conversation, max_messages_limit: max_messages, max_age_days_limit: max_age_days)
      return true if conversation.blank?
      return false if conversation.created_at < max_age_days_limit.days.ago

      real_messages_count = conversation.messages.reorder(nil).where(message_type: REAL_MESSAGE_TYPES, private: false).count
      return false if real_messages_count >= max_messages_limit

      !conversation.messages.reorder(nil).exists?(
        message_type: Message.message_types[:outgoing],
        private: false,
        sender_type: 'User'
      )
    end

    def eligible_agents_for_conversation(candidates, conversation, account_id:)
      candidate_list = Array(candidates)
      return candidate_list if candidate_list.empty? || conversation.blank? || new_lead?(conversation)

      exclude_only_new_leads_agents(candidate_list, account_id: account_id)
    end

    def exclude_only_new_leads_agents(candidates, account_id:)
      candidate_list = Array(candidates)
      return candidate_list if candidate_list.empty?

      restricted_ids = restricted_user_ids_for(account_id)
      return candidate_list if restricted_ids.empty?

      candidate_list.reject { |candidate| restricted_ids.include?(extract_user_id(candidate)) }
    end

    def restricted_user_ids_for(account_id)
      AccountUser.where(account_id: account_id, only_new_leads: true).pluck(:user_id).to_set
    end

    private

    def extract_user_id(candidate)
      return candidate.id if candidate.is_a?(User)
      return candidate.user_id if candidate.respond_to?(:user_id)

      candidate.respond_to?(:user) ? candidate.user&.id : nil
    end
  end
end
