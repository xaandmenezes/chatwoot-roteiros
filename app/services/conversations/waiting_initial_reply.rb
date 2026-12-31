class Conversations::WaitingInitialReply
  INCOMING_TYPE = Message.message_types[:incoming]
  OUTGOING_TYPE = Message.message_types[:outgoing]
  AGENT_ROLE = AccountUser.roles[:agent]

  class << self
    def scope(relation)
      relation.where(Arel.sql(predicate_sql))
    end

    def filter_sql_for_user(user_id)
      ActiveRecord::Base.sanitize_sql_array(
        ["CASE WHEN conversations.assignee_id = :user_id THEN (#{predicate_sql}) ELSE FALSE END", { user_id: user_id }]
      )
    end

    def ids_for(conversations)
      ids = Array(conversations).filter_map(&:id).uniq
      return Set.new if ids.empty?

      Conversation.where(id: ids).where(Arel.sql(predicate_sql)).pluck(:id).to_set
    end

    def match?(conversation)
      return false if conversation.blank? || conversation.new_record?

      Conversation.where(id: conversation.id).where(Arel.sql(predicate_sql)).exists?
    end

    def predicate_sql
      @predicate_sql ||= build_predicate_sql
    end

    private

    def build_predicate_sql
      [
        'EXISTS (SELECT 1 FROM LATERAL (',
        latest_public_message_sql,
        ") latest_msg WHERE latest_msg.message_type = #{OUTGOING_TYPE}",
        "AND NOT (#{human_agent_sender_sql})",
        "AND (COALESCE(latest_msg.additional_attributes, '{}'::jsonb) -> '#{Ryze::OutboundDelivery::DELIVERY_KEY}') IS NULL",
        "AND (COALESCE(NULLIF(latest_msg.content_attributes #>> '{}', ''), '{}')::jsonb ->> 'forwarded_message_id') IS NULL",
        "AND NOT EXISTS (#{other_outgoing_message_sql})",
        "AND EXISTS (#{incoming_message_sql}))"
      ].join(' ')
    end

    def latest_public_message_sql
      'SELECT m.id, m.message_type, m.sender_type, m.sender_id, m.created_at, m.additional_attributes, m.content_attributes ' \
        'FROM messages m ' \
        'WHERE m.conversation_id = conversations.id AND m.account_id = conversations.account_id ' \
        "AND m.message_type IN (#{INCOMING_TYPE}, #{OUTGOING_TYPE}) AND m.private = FALSE " \
        'ORDER BY m.created_at DESC, m.id DESC LIMIT 1'
    end

    def human_agent_sender_sql
      "COALESCE(latest_msg.sender_type, '') = 'User' AND EXISTS (" \
        'SELECT 1 FROM account_users au ' \
        'WHERE au.account_id = conversations.account_id ' \
        "AND au.user_id = latest_msg.sender_id AND au.role = #{AGENT_ROLE})"
    end

    def reopened_episode_sql
      'conversations.status_changed_at IS NOT NULL ' \
        "AND conversations.status_changed_at > conversations.created_at + INTERVAL '1 second' " \
        "AND latest_msg.created_at >= date_trunc('second', conversations.status_changed_at)"
    end

    def explicit_automated_outgoing_sql(alias_name)
      "COALESCE(#{alias_name}.sender_type, '') IN ('AgentBot', 'Captain::Assistant') " \
        "OR (COALESCE(NULLIF(#{alias_name}.content_attributes #>> '{}', ''), '{}')::jsonb ->> 'automation_rule_id') IS NOT NULL"
    end

    def other_outgoing_message_sql
      'SELECT 1 FROM messages m_other_out ' \
        'WHERE m_other_out.conversation_id = conversations.id AND m_other_out.account_id = conversations.account_id ' \
        "AND m_other_out.message_type = #{OUTGOING_TYPE} AND m_other_out.private = FALSE " \
        'AND m_other_out.id <> latest_msg.id ' \
        "AND NOT (#{explicit_automated_outgoing_sql('m_other_out')}) " \
        "AND (COALESCE(NULLIF(m_other_out.content_attributes #>> '{}', ''), '{}')::jsonb ->> 'forwarded_message_id') IS NULL " \
        "AND (NOT (#{reopened_episode_sql}) OR m_other_out.created_at >= date_trunc('second', conversations.status_changed_at))"
    end

    def incoming_message_sql
      'SELECT 1 FROM messages m_in ' \
        'WHERE m_in.conversation_id = conversations.id AND m_in.account_id = conversations.account_id ' \
        "AND m_in.message_type = #{INCOMING_TYPE} AND m_in.private = FALSE " \
        'AND (m_in.created_at < latest_msg.created_at OR (m_in.created_at = latest_msg.created_at AND m_in.id < latest_msg.id)) ' \
        "AND (NOT (#{reopened_episode_sql}) OR m_in.created_at >= date_trunc('second', conversations.status_changed_at) - INTERVAL '5 seconds')"
    end
  end
end
