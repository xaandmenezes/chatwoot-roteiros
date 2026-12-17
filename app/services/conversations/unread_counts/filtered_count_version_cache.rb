require 'zlib'

class Conversations::UnreadCounts::FilteredCountVersionCache
  attr_reader :account, :user, :store

  def initialize(account:, user:, store:)
    @account = account
    @user = user
    @store = store
  end

  def built_in_filter = { account_version: account_version, built_in_filter_version: built_in_filter_version }

  def folder_index = { folder_index_version: store.folder_index_version(account_id: account.id, user_id: user.id) }

  def filter(filter_id)
    {
      account_version: account_version,
      filter_version: filter_version(filter_id),
      owner_built_in_filter_version: built_in_filter_version
    }
  end

  def restricted_inbox?
    restricted_inbox_id.present? || team_restricted_inbox_ids.any?
  end

  private

  def restricted_inbox_id
    return @restricted_inbox_id if defined?(@restricted_inbox_id)

    inbox_id = Conversations::AssignmentAccess.inbox_id
    @restricted_inbox_id = inbox_id && account.inboxes.exists?(id: inbox_id) ? inbox_id : nil
  end

  def team_restricted_inbox_ids
    return @team_restricted_inbox_ids if defined?(@team_restricted_inbox_ids)

    @team_restricted_inbox_ids = Conversations::TeamVisibility.restricted_inbox_ids(account).sort
  end

  def account_version
    @account_version ||= begin
      version = store.conversation_version(account.id)
      # A pre-activation snapshot contains broader counts even if the account version is unchanged.
      restricted_inbox? ? (version << 64) + restricted_version_suffix : version
    end
  end

  def restricted_version_suffix
    return restricted_inbox_id if team_restricted_inbox_ids.empty?

    Zlib.crc32("a:#{restricted_inbox_id}|t:#{team_restricted_inbox_ids.join(',')}")
  end

  def built_in_filter_version = @built_in_filter_version ||= store.built_in_filter_version(account_id: account.id, user_id: user.id)

  def filter_version(filter_id) = (@filter_versions ||= {})[filter_id] ||= store.filter_version(account_id: account.id, filter_id: filter_id)
end
