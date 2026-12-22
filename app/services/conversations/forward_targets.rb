class Conversations::ForwardTargets
  def self.valid_binding?(conversation)
    binding = conversation.contact_inbox
    return false unless binding&.contact_id == conversation.contact_id && binding.inbox_id == conversation.inbox_id
    return false unless conversation.contact.account_id == conversation.account_id
    return true unless Ryze::WhatsappJid.group_conversation?(conversation)

    Ryze::GroupConversations.group?(conversation)
  end

  def initialize(source, user)
    @source = source
    @user = user
    @account = source.account
  end

  def search(query)
    predicate = Contact.arel_table[:name].matches("%#{ActiveRecord::Base.sanitize_sql_like(query)}%")
    matches = candidates.where(predicate).order(last_activity_at: :desc, id: :desc).limit(15)
    seen_contacts = Set.new
    matches.preload(:contact, :contact_inbox, :inbox).filter_map do |conversation|
      next unless self.class.valid_binding?(conversation)

      contact = conversation.contact
      next unless seen_contacts.add?(contact.id)

      name = display_name(contact)
      next unless name.to_s.downcase.include?(query.downcase)

      { id: conversation.display_id, contact_id: contact.id, name: name, group: Ryze::GroupConversations.group?(conversation) }
    end
  end

  def new_targets(query)
    return [] unless new_conversations_enabled?

    predicate = Contact.arel_table[:name].matches("%#{ActiveRecord::Base.sanitize_sql_like(query)}%")
    unused_bindings.where(predicate).order(:id).limit(15).preload(:contact).filter_map do |binding|
      next unless reachable?(binding)

      name = display_name(binding.contact)
      next unless name.to_s.downcase.include?(query.downcase)

      { contact_inbox_id: binding.id, contact_id: binding.contact_id, name: name, group: Ryze::GroupConversations.group_jid?(binding.source_id) }
    end
  end

  def start!(target)
    raise ActiveRecord::RecordNotFound unless new_conversations_enabled?

    binding = unused_bindings.lock.find_by!(id: target[:contact_inbox_id], contact_id: target[:contact_id])
    raise ActiveRecord::RecordNotFound unless reachable?(binding)
    raise ActiveRecord::RecordNotFound if @source.inbox.conversations.exists?(contact_id: binding.contact_id)

    ConversationBuilder.new(params: { assignee_id: @user.id }, contact_inbox: binding, user: @user).perform
  end

  private

  def new_conversations_enabled?
    inbox = @source.inbox
    return false if Conversations::AssignmentAccess.enabled?(inbox) && !inbox.inbox_members.exists?(user_id: @user.id)

    Ryze::HistoryBinding.direct_inbox?(inbox) || Ryze::GroupConversations.enabled_inbox?(inbox)
  end

  def unused_bindings
    @source.inbox.contact_inboxes.joins(:contact).where(contacts: { account_id: @account.id, blocked: false })
           .where.not(contact_id: @source.inbox.conversations.select(:contact_id))
           .where(ContactInbox.arel_table[:source_id].eq(Contact.arel_table[:identifier]))
  end

  def reachable?(binding)
    return Ryze::GroupConversations.enabled_inbox?(@source.inbox) if Ryze::GroupConversations.group_jid?(binding.source_id)

    Ryze::HistoryBinding.direct_inbox?(@source.inbox) && Ryze::OutgoingEditEligibility::DIRECT_JID.match?(binding.source_id)
  end

  def candidates
    scope = @account.conversations.where(inbox_id: @source.inbox_id).where.not(contact_id: @source.contact_id)
    visible = Conversations::PermissionFilterService.new(scope, @user, @account).perform
    visible.joins(:contact).where(contacts: { blocked: false, account_id: @account.id })
  end

  def display_name(contact)
    return contact.name if Contacts::PiiVisibility.current_user_can_view_phone?(account: @account)

    Contacts::PiiRedactor.safe_name(contact.name, contact_id: contact.id, phone_number: contact.phone_number)
  end
end
