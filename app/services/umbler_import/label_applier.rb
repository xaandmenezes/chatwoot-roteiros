class UmblerImport::LabelApplier
  COLORS = UmblerLabels::LabelWriter::COLORS

  Resolution = Struct.new(:contact_labels, :conversation_labels, :skipped_labels, keyword_init: true)

  def initialize(account:, catalog: {})
    @account = account
    @catalog = catalog || {}
  end

  def resolve(chat)
    skipped = []
    contact_labels = resolve_refs(Array(chat.dig('contact', 'tags')), skipped)
    conversation_labels = resolve_refs(Array(chat['tags']), skipped)
    Resolution.new(
      contact_labels: contact_labels,
      conversation_labels: conversation_labels,
      skipped_labels: skipped.uniq
    )
  end

  def apply!(contact:, conversation:, resolution:)
    apply_to_record(contact, resolution.contact_labels) if contact && resolution.contact_labels.any?
    apply_to_conversation(conversation, resolution.conversation_labels) if conversation && resolution.conversation_labels.any?
  end

  private

  def resolve_refs(refs, skipped)
    refs.filter_map { |ref| resolve_ref(ref, skipped) }
        .uniq { |attrs| attrs.fetch(:title) }
        .sort_by { |attrs| attrs.fetch(:title) }
  end

  def resolve_ref(ref, skipped)
    tag = lookup_tag(ref)
    raw_name = tag&.fetch('name', nil)
    title = normalize_title(raw_name)
    unless title
      skipped << (raw_name.presence || ref.to_s)
      return nil
    end

    {
      title: title,
      color: COLORS[tag['color']],
      description: tag['description']
    }.compact
  end

  def lookup_tag(ref)
    return @catalog[ref] || { 'name' => ref } if ref.is_a?(String)
    return unless ref.is_a?(Hash)

    catalog_tag = @catalog[ref['id']] if ref['id'].present?
    catalog_tag ? ref.merge(catalog_tag.compact) : ref
  end

  def normalize_title(name)
    return unless name.is_a?(String)

    direct = name.unicode_normalize(:nfc).strip.downcase.gsub(/[[:space:]]+/, '-')
    candidate = if RegexHelper::UNICODE_CHARACTER_NUMBER_HYPHEN_UNDERSCORE.match?(direct)
                  direct
                else
                  direct.gsub(/[^\p{L}\p{N}_-]+/, '-').squeeze('-').gsub(/\A[_-]+|[_-]+\z/, '')
                end
    candidate = candidate.truncate(ApplicationRecord::MAX_STRING_COLUMN_LENGTH, omission: '').gsub(/[_-]+\z/, '')
    candidate if RegexHelper::UNICODE_CHARACTER_NUMBER_HYPHEN_UNDERSCORE.match?(candidate)
  end

  def apply_to_record(record, label_attributes)
    tags = persist_labels_and_tags(label_attributes)
    present_ids = record.taggings.where(context: 'labels').pluck(:tag_id)
    new_tags = tags.reject { |tag| present_ids.include?(tag.id) }

    # Create taggings directly so contact/conversation callbacks and webhooks do not fire.
    new_tags.each { |tag| record.taggings.create!(tag: tag, context: 'labels') }
  end

  def apply_to_conversation(conversation, label_attributes)
    apply_to_record(conversation, label_attributes)
    tag_name = ActsAsTaggableOn::Tag.arel_table[:name]
    titles = conversation.taggings.where(context: 'labels').joins(:tag).order(tag_name.asc).pluck(tag_name)
    # Update cached_label_list without firing Conversation update callbacks or PSR sync jobs.
    conversation.update_columns(cached_label_list: titles.join("#{ActsAsTaggableOn.delimiter} ")) # rubocop:disable Rails/SkipsModelValidations
  end

  def persist_labels_and_tags(label_attributes)
    label_attributes.each { |attrs| ensure_catalog_label(attrs) }
    titles = label_attributes.pluck(:title)
    tags = ActsAsTaggableOn::Tag.find_or_create_all_with_like_by_name(titles)
    raise UmblerImport::Client::Error, 'Could not persist Chatwoot tags' unless tags.all?(&:persisted?)

    tags.uniq(&:id)
  end

  def ensure_catalog_label(attributes)
    title = attributes.fetch(:title)
    existing = @account.labels.find_by(title: title)
    return existing if existing

    now = Time.current
    row = {
      account_id: @account.id,
      title: title,
      color: attributes[:color].presence || '#1f93ff',
      description: attributes[:description],
      created_at: now,
      updated_at: now
    }
    # Use insert_all to avoid AccountCacheRevalidator dispatching ActionCable/EventDispatcherJob during imports.
    Label.insert_all([row], unique_by: %i[title account_id]) # rubocop:disable Rails/SkipsModelValidations
    @account.labels.find_by!(title: title)
  end
end
