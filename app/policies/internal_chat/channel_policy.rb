class InternalChat::ChannelPolicy < ApplicationPolicy
  def index?
    account_user.present?
  end

  def show?
    same_account? && accessible_channel?
  end

  def create?
    account_user.present?
  end

  def update?
    same_account? && !record.direct_message? && channel_manager?
  end

  def destroy?
    same_account? && !record.direct_message? && channel_manager?
  end

  def join?
    same_account? && record.public_channel? && record.active?
  end

  def leave?
    same_account? && !record.direct_message? && record.member?(user)
  end

  def mark_read?
    same_account? && accessible_channel?
  end

  def preferences?
    same_account? && record.member?(user)
  end

  def typing?
    same_account? && record.active? && accessible_channel?
  end

  def manage_members?
    same_account? && !record.direct_message? && channel_manager?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      scope.where(account_id: account.id).visible_to_user(user)
    end
  end

  private

  def same_account?
    account.present? && account_user.present? && record.account_id == account.id
  end

  def accessible_channel?
    record.public_channel? || record.member?(user)
  end

  def channel_manager?
    administrator? || record.admin_member?(user)
  end

  def administrator?
    account_user&.administrator? || false
  end
end
