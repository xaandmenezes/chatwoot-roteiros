class Psr::BacklogCleanup::CacheInvalidator
  def self.invalidate!(account)
    Conversations::UnreadCounts::Store.clear_account!(account.id)
    Conversations::UnreadCounts::FilteredCountInvalidator.new(account).conversation_changed!
  rescue Redis::BaseError => e
    Rails.logger.warn("[PSR::BacklogCleanup] Could not invalidate unread caches for account #{account.id}: #{e.class}")
  end
end
