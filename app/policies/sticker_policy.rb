class StickerPolicy < ApplicationPolicy
  def index?
    account_member?
  end

  def show?
    account_member? && same_account?
  end

  def download?
    show?
  end

  def create?
    administrator?
  end

  def update?
    administrator? && same_account?
  end

  def archive?
    administrator? && same_account?
  end

  def unarchive?
    administrator? && same_account?
  end

  def update_settings?
    administrator?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      account_user.present? && account.present? ? scope.where(account_id: account.id) : scope.none
    end
  end

  private

  def account_member?
    @account_user.present? && @account.present?
  end

  def administrator?
    account_member? && @account_user.administrator?
  end

  def same_account?
    @account.present? && @record.respond_to?(:account_id) && @record.account_id == @account.id
  end
end

StickerPolicy.prepend_mod_with('StickerPolicy')
