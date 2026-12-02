class InternalChat::PollPolicy < ApplicationPolicy
  def vote?
    same_account? && channel_accessible?
  end

  def withdraw_vote?
    same_account? && channel_accessible?
  end

  private

  def same_account?
    account.present? && account_user.present? && record.message.account_id == account.id
  end

  def channel_accessible?
    channel = record.message.channel
    channel.account_id == account.id && (channel.public_channel? || channel.member?(user))
  end
end
