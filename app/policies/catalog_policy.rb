class CatalogPolicy < ApplicationPolicy
  def index?
    account_member?
  end

  def show?
    account_member?
  end

  def download?
    show?
  end

  def create?
    administrator?
  end

  def update?
    administrator?
  end

  def archive?
    administrator?
  end

  def unarchive?
    administrator?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      account_user.present? ? scope.all : scope.none
    end
  end

  private

  def account_member?
    @account_user.present?
  end

  def administrator?
    @account_user&.administrator?
  end
end

CatalogPolicy.prepend_mod_with('CatalogPolicy')
