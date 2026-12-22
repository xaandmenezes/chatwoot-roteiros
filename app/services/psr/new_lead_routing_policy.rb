class Psr::NewLeadRoutingPolicy
  DEFAULT_MAX_OUTGOING_MESSAGES = 1
  DEFAULT_MAX_AGE_DAYS = 3
  REAL_MESSAGE_TYPES = [
    Message.message_types[:incoming],
    Message.message_types[:outgoing]
  ].freeze

  class << self
    def max_outgoing_messages
      configured = Integer(ENV.fetch('PSR_NEW_LEAD_MAX_OUTGOING_MESSAGES', nil).to_s, 10, exception: false)
      configured && !configured.negative? ? configured : DEFAULT_MAX_OUTGOING_MESSAGES
    end

    def max_age_days
      configured = Integer(ENV.fetch('PSR_NEW_LEAD_MAX_AGE_DAYS', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_MAX_AGE_DAYS
    end

    def new_lead?(conversation, max_outgoing_limit: max_outgoing_messages, max_age_days_limit: max_age_days)
      return true if conversation.blank?
      return false if conversation.created_at < max_age_days_limit.days.ago

      public_msgs = conversation.messages.reorder(nil).where(private: false)
      return false unless public_msgs.exists?(message_type: Message.message_types[:incoming])
      return false if public_msgs.where(message_type: Message.message_types[:outgoing]).count > max_outgoing_limit

      !agent_replied?(public_msgs, conversation.account_id)
    end

    def agent_replied?(public_msgs, account_id)
      agent_ids = AccountUser.where(account_id: account_id, role: :agent).select(:user_id)
      public_msgs.exists?(message_type: Message.message_types[:outgoing], sender_type: 'User', sender_id: agent_ids)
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
