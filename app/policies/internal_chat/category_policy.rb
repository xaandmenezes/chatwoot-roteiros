class InternalChat::CategoryPolicy < ApplicationPolicy
  def index?
    account_user.present?
  end

  def create?
    administrator?
  end

  def update?
    same_account? && administrator?
  end

  def destroy?
    same_account? && administrator?
  end

  private

  def same_account?
    account.present? && record.account_id == account.id
  end

  def administrator?
    account_user&.administrator? || false
  end
end
