class InternalChat::SearchService
  DEFAULT_LIMIT = 25
  MAX_LIMIT = 50

  def initialize(account:, user:, query:, channel_id: nil, limit: DEFAULT_LIMIT)
    @account = account
    @user = user
    @query = query.to_s.strip
    @channel_id = channel_id
    @limit = [limit.to_i.positive? ? limit.to_i : DEFAULT_LIMIT, MAX_LIMIT].min
  end

  def perform
    return { channels: [], messages: [] } if query.blank?

    {
      channels: matching_channels,
      messages: matching_messages
    }
  end

  private

  attr_reader :account, :user, :query, :channel_id, :limit

  def pattern
    @pattern ||= "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
  end

  def accessible_channels
    @accessible_channels ||= account.internal_chat_channels.visible_to_user(user)
  end

  def matching_channels
    channel_table = InternalChat::Channel.arel_table
    accessible_channels
      .where(channel_table[:name].matches(pattern).or(channel_table[:description].matches(pattern)))
      .includes(:members, :users)
      .order(last_activity_at: :desc)
      .limit(limit)
  end

  def matching_messages
    message_table = InternalChat::Message.arel_table
    scope = account.internal_chat_messages
                   .where(internal_chat_channel_id: accessible_channels.select(:id))
                   .where(message_table[:content].matches(pattern))
    scope = scope.where(internal_chat_channel_id: channel_id.to_i) if channel_id.present?
    scope.includes(:sender, :channel, :reactions, attachments: { file_attachment: :blob }, poll: :options)
         .order(created_at: :desc)
         .limit(limit)
  end
end
