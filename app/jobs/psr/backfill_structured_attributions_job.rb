class Psr::BackfillStructuredAttributionsJob < ApplicationJob
  queue_as :low

  def perform(account_id, options = {})
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    account = Psr::AccountResolver.resolve!(account_id)
    result = Psr::AttributionBackfill::Runner.new(account: account, **options.to_h.symbolize_keys).perform
    Psr::AttributionBackfill::Reporter.format_lines(result).each { |line| Rails.logger.info(line) }
    result
  end
end
