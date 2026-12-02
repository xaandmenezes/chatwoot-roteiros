class InternalChat::ConversationMentionService
  CONVERSATION_MENTION_REGEX = /(?<![\w#])#(\d+)\b/

  def self.extract_display_ids(content)
    return [] if content.blank?

    content.scan(CONVERSATION_MENTION_REGEX).flatten.map(&:to_i).uniq
  end

  def initialize(account:, user:, account_user: nil)
    @account = account
    @user = user
    @account_user = account_user || AccountUser.find_by(account_id: account.id, user_id: user.id)
  end

  def resolve(display_ids)
    ids = Array(display_ids).map(&:to_i).uniq
    return [] if ids.empty?

    conversations_by_display_id = load_conversations(ids)
    ids.map { |display_id| serialize_mention(display_id, conversations_by_display_id[display_id]) }
  end

  private

  attr_reader :account, :user, :account_user

  def load_conversations(display_ids)
    account.conversations
           .includes(:contact, :inbox, :assignee)
           .where(display_id: display_ids)
           .index_by(&:display_id)
  end

  def serialize_mention(display_id, conversation)
    if conversation.present? && authorized?(conversation)
      {
        id: conversation.id,
        display_id: conversation.display_id,
        authorized: true,
        status: conversation.status,
        contact_name: conversation.contact&.name,
        inbox_name: conversation.inbox&.name,
        assignee_name: conversation.assignee&.name
      }
    else
      {
        id: nil,
        display_id: display_id,
        authorized: false
      }
    end
  end

  def authorized?(conversation)
    return false if account_user.blank?

    ConversationPolicy.new(
      { user: user, account: account, account_user: account_user },
      conversation
    ).show?
  end
end
