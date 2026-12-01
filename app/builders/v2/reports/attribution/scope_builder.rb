class V2::Reports::Attribution::ScopeBuilder
  include V2::Reports::Attribution::FieldNodes

  def initialize(account:, user:, query:, funnel_metrics:)
    @account = account
    @user = user
    @query = query
    @funnel_metrics = funnel_metrics
  end

  def base_conversations
    @base_conversations ||= begin
      scope = Conversations::PermissionFilterService.new(account.conversations, user, account).perform
      scope = exclude_whatsapp_groups(scope)
      scope = scope.left_outer_joins(:psr_conversation_attribution)
      scope = scope.joins(:contact) if query.attribution_scope == 'first_touch'
      scope = apply_optional_filters(scope)
      apply_channel_filter(scope)
    end
  end

  def conversations_for_range(target_range)
    base_conversations.where(conversations: { created_at: target_range })
  end

  def scoped_conversations
    @scoped_conversations ||= conversations_for_range(query.range)
  end

  def rows_scope
    @rows_scope ||= if query.date_mode == 'closed_at'
                      ids = funnel_metrics.closed_at_transitions('converted', base_scope: base_conversations, range: query.range)
                                          .select(:conversation_id).distinct
                      base_conversations.where(id: ids)
                    else
                      scoped_conversations
                    end
  end

  def tracked_scope(scope)
    channel_node = attribution_node(:channel, query.attribution_scope)
    scope.where(Psr::ConversationAttribution.arel_table[:id].not_eq(nil).or(channel_node.in(ATTRIBUTED_CHANNELS)))
  end

  private

  attr_reader :account, :user, :query, :funnel_metrics

  def apply_optional_filters(scope)
    scope = scope.where(inbox_id: query.inbox_ids) if query.inbox_ids.present?
    scope = scope.where(assignee_id: query.assignee_id) if query.assignee_id.present?
    scope = apply_label_filter(scope) if query.label.present?
    scope
  end

  def exclude_whatsapp_groups(scope)
    whatsapp_jid = json_text_node(Conversation.arel_table, :additional_attributes, 'whatsapp_jid')
    scope.where.not(whatsapp_jid.not_eq(nil).and(whatsapp_jid.matches('%@g.us')))
  end

  def apply_label_filter(scope)
    conv_ids = ActsAsTaggableOn::Tagging
               .joins(:tag)
               .where(taggable_type: 'Conversation', context: 'labels', tags: { name: query.label })
               .select(:taggable_id)
    contact_ids = ActsAsTaggableOn::Tagging
                  .joins(:tag)
                  .where(taggable_type: 'Contact', context: 'labels', tags: { name: query.label })
                  .select(:taggable_id)
    scope.where(id: conv_ids).or(scope.where(contact_id: contact_ids))
  end

  def apply_channel_filter(scope)
    return scope if query.origin_channel.blank?

    channel_node = attribution_node(:channel, query.attribution_scope)
    if query.origin_channel == 'untracked'
      attr_table = Psr::ConversationAttribution.arel_table
      scope.where(attr_table[:id].eq(nil).and(channel_node.eq(nil).or(channel_node.not_in(ATTRIBUTED_CHANNELS))))
    else
      scope.where(channel_node.eq(query.origin_channel))
    end
  end
end
