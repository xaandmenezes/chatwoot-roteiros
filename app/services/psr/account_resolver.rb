module Psr::AccountResolver
  module_function

  def resolve!(account_id)
    return Account.find(account_id) if account_id.present?

    account_count = Account.count
    return Account.first if account_count == 1

    raise ArgumentError,
          "Informe a conta explicitamente (ACCOUNT_ID=<id> ou rake task[<id>]); existem #{account_count} contas."
  end
end
