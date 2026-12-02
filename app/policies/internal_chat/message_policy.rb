class InternalChat::MessagePolicy < ApplicationPolicy
  def index?
    same_account? && channel_accessible?
  end

  def show?
    same_account? && channel_accessible?
  end

  def create?
    same_account? && record.channel.active? && channel_accessible?
  end

  def update?
    same_account? && channel_accessible? && sender?
  end

  def destroy?
    same_account? && channel_accessible? && (sender? || channel_manager?)
  end

  private

  def same_account?
    account.present? && account_user.present? && record.account_id == account.id && record.channel.account_id == account.id
  end

  def channel_accessible?
    record.channel.public_channel? || record.channel.member?(user)
  end

  def sender?
    record.sender_id == user.id
  end

  def channel_manager?
    account_user&.administrator? || record.channel.admin_member?(user)
  end
end
