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
  # replacement one. Attribution listeners run on contact.updated and can tag the same
  # record while this migration is running, so each save is guarded: records that are
  # already migrated are skipped, and a uniqueness conflict is retried once after
  # reloading — a concurrent writer that leaves the record migrated wins the race.
  def retag(legacy_title, replacement_title)
    migrate_records(account.conversations.tagged_with(legacy_title), legacy_title, replacement_title)
    migrate_records(account.contacts.tagged_with(legacy_title), legacy_title, replacement_title)
  end

  def migrate_records(records, legacy_title, replacement_title)
    records.find_in_batches do |batch|
      batch.each { |record| migrate_record(record, legacy_title, replacement_title) }
    end
  end

  def migrate_record(record, legacy_title, replacement_title)
    attempt_retag(record, legacy_title, replacement_title)
  rescue ActiveRecord::RecordInvalid
    record.reload
    return if migrated?(record, legacy_title, replacement_title)

    attempt_retag(record, legacy_title, replacement_title)
  end

  def attempt_retag(record, legacy_title, replacement_title)
    record.reload
    return if migrated?(record, legacy_title, replacement_title)

    record.label_list.remove(legacy_title)
    record.label_list.add(replacement_title)
    record.save!
  end

  def migrated?(record, legacy_title, replacement_title)
    record.label_list.include?(replacement_title) && !record.label_list.include?(legacy_title)
  end

  def tagged_records?(title)
    account.conversations.tagged_with(title).exists? || account.contacts.tagged_with(title).exists?
  end
end
