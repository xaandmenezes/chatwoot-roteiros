class Psr::Interests::TagApplier
  CONTACT_META_KEY = 'psr_tour_interests'.freeze

  def initialize(conversation)
    @conversation = conversation
    @account = conversation&.account
    @contact = conversation&.contact
  end

  def apply(raw_interests, replace: false, source: 'ai')
    return { applied: [], labels: [] } unless @conversation && @account && @contact
    return { applied: [], labels: [] } if Psr::MessageEligibility.group_conversation?(@conversation)

    catalog = Psr::Interests::CatalogService.list(@account)
    resolved = resolve_tags(raw_interests, catalog, allow_custom: source != 'ai')
    return { applied: [], labels: current_interest_tags(catalog) } if resolved.empty? && !replace

    ensure_labels(resolved)
    updated_tags = persist_labels(resolved.pluck('slug'), catalog, replace: replace)
    persist_contact_metadata(updated_tags, source)

    { applied: resolved.pluck('slug'), labels: updated_tags }
  end

  def current_interest_tags(catalog = Psr::Interests::CatalogService.list(@account))
    return [] unless @contact && @conversation

    catalog_slugs = catalog.pluck('slug').to_set
    prefix = Psr::Interests::CatalogService::TAG_PREFIX
    combined = (@contact.label_list + @conversation.label_list).uniq
    combined.select { |tag| catalog_slugs.include?(tag) || tag.start_with?(prefix) }.sort
  end

  private

  def resolve_tags(raw_interests, catalog, allow_custom:)
    entries = Array(raw_interests).filter_map do |raw|
      match_catalog_entry(raw, catalog) || (build_custom_entry(raw) if allow_custom)
    end
    entries.uniq { |entry| entry['slug'] }
  end

  def match_catalog_entry(raw, catalog)
    needle = normalize_text(raw)
    return nil if needle.blank?

    catalog.find do |entry|
      entry['slug'] == needle ||
        normalize_text(entry['name']) == needle ||
        needle.include?(normalize_text(entry['name'])) ||
        normalize_text(entry['name']).include?(needle)
    end
  end

  def build_custom_entry(raw)
    name = raw.to_s.strip
    slug = Psr::Interests::CatalogService.slugify(name)
    return nil unless slug

    { 'name' => name, 'slug' => slug, 'source' => 'manual' }
  end

  def normalize_text(text)
    I18n.transliterate(text.to_s).downcase.strip
  end

  def ensure_labels(entries)
    Psr::Interests::CatalogService.ensure_account_labels(@account, entries)
  end

  def persist_labels(target_slugs, catalog, replace:)
    managed_slugs = managed_slugs_set(catalog)
    apply_to_record(@conversation, target_slugs, managed_slugs, replace: replace)
    apply_to_record(@contact, target_slugs, managed_slugs, replace: replace)
    current_interest_tags(catalog)
  end

  def managed_slugs_set(catalog)
    prefix = Psr::Interests::CatalogService::TAG_PREFIX
    existing_prefixed = (@contact.label_list + @conversation.label_list).select { |label| label.start_with?(prefix) }
    (catalog.pluck('slug') + existing_prefixed).to_set
  end

  def apply_to_record(record, target_slugs, managed_slugs, replace:)
    current = record.label_list
    desired = if replace
                (current.reject { |label| managed_slugs.include?(label) } + target_slugs).uniq
              else
                (current + target_slugs).uniq
              end
    return if desired.sort == current.sort

    record.update_labels(desired)
  end

  def persist_contact_metadata(tags, source)
    @contact.with_lock do
      attrs = (@contact.additional_attributes || {}).merge(
        CONTACT_META_KEY => {
          'tags' => tags,
          'source' => source.to_s,
          'updated_at' => Time.current.iso8601
        }
      )
      @contact.update!(additional_attributes: attrs)
    end
  end
end
