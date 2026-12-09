module InternalChat::Serializers
  extend ActiveSupport::Concern
  include InternalChat::MessageSerializers

  private

  def category_json(category)
    {
      id: category.id,
      account_id: category.account_id,
      name: category.name,
      position: category.position,
      created_at: category.created_at,
      updated_at: category.updated_at
    }
  end

  def channel_json(channel)
    membership = channel.membership_for(Current.user)
    channel.push_event_data.merge(
      name: channel.display_name_for(Current.user),
      created_by_id: channel.created_by_id,
      messages_count: channel.messages_count,
      unread_count: channel.unread_count_for(Current.user),
      is_member: membership.present?,
      muted: membership&.muted || false,
      favorited: membership&.favorited || false,
      hidden: membership&.hidden || false,
      membership: membership_json(membership),
      members: channel.members.includes(:user).map { |member| member_json(member) }
    )
  end

  def membership_json(membership)
    return nil if membership.blank?

    {
      id: membership.id,
      role: membership.role,
      muted: membership.muted,
      last_read_at: membership.last_read_at,
      favorited: membership.favorited,
      hidden: membership.hidden
    }
  end

  def member_json(member)
    {
      id: member.id,
      user_id: member.user_id,
      role: member.role,
      muted: member.muted,
      favorited: member.favorited,
      last_read_at: member.last_read_at,
      user: member.user&.push_event_data
    }
  end
end
