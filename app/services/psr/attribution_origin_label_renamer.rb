class Psr::AttributionOriginLabelRenamer
  LABEL_RENAMES = {
    'origem-meta-ads' => 'meta-ads',
    'origem-link-rastreado' => 'link-rastreado'
  }.freeze

  def initialize(account)
    @account = account
  end

  # Returns one entry per reconciled pair so the rake task can report what it did.
  def perform
    LABEL_RENAMES.filter_map { |legacy_title, replacement_title| reconcile(legacy_title, replacement_title) }
  end

  private

  attr_reader :account

  def reconcile(legacy_title, replacement_title)
    return unless account.labels.exists?(title: legacy_title)

    if account.labels.exists?(title: replacement_title)
      merge(legacy_title, replacement_title)
    else
      rename(legacy_title, replacement_title)
    end

    { legacy: legacy_title, replacement: replacement_title }
  end

  def rename(legacy_title, replacement_title)
    account.labels.find_by!(title: legacy_title).update!(title: replacement_title)
    retag(legacy_title, replacement_title)
  end

  def merge(legacy_title, replacement_title)
    retag(legacy_title, replacement_title)
    legacy_label = account.labels.find_by(title: legacy_title)
    legacy_label.destroy! if legacy_label && !tagged_records?(legacy_title)
  end

  # Moves every tagged contact/conversation of this account from the legacy title to the
  # replacement one. Adding an existing title to a taggable is a no-op, so repeated runs
  # never duplicate tags.
  def retag(legacy_title, replacement_title)
    Labels::UpdateService.new(
      new_label_title: replacement_title,
      old_label_title: legacy_title,
      account_id: account.id
    ).perform
  end

  def tagged_records?(title)
    account.conversations.tagged_with(title).exists? || account.contacts.tagged_with(title).exists?
  end
end
