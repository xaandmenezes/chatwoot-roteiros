class Psr::Interests::CatalogService
  SETTINGS_KEY = 'psr_tour_interest_tags'.freeze
  TAG_PREFIX = 'interesse-'.freeze
  LABEL_COLOR = '#0EA5E9'.freeze
  DEFAULT_TOURS = [
    'Trancoso',
    'Arraial d\'Ajuda',
    'Caraíva',
    'Recife de Fora',
    'Coroa Alta',
    'Praia do Espelho',
    'City Tour Histórico',
    'Quadriciclo',
    'Mergulho',
    'Transfer Aeroporto'
  ].freeze

  class << self
    def list(account)
      stored = account.internal_attributes&.[](SETTINGS_KEY)
      entries = stored.is_a?(Array) && stored.any? ? stored : default_entries
      normalize_entries(entries)
    end

    def prompt_names(account)
      list(account).pluck('name')
    end

    def save!(account, raw_entries)
      normalized = normalize_entries(raw_entries)
      account.with_lock do
        attrs = (account.internal_attributes || {}).merge(SETTINGS_KEY => normalized)
        account.update!(internal_attributes: attrs)
      end
      ensure_account_labels(account, normalized)
      normalized
    end

    def import_from_viari!(account:, user:)
      config = Viari::Configuration.for(account)
      raise Viari::Client::Unavailable, 'Viari integration not configured' unless config.enabled?

      actor = config.actor_for(user)
      status, result = Viari::Client.new(config, actor).get('catalogo')
      raise Viari::Client::Unavailable, "Viari catalog returned #{status}" unless status < 300 && result['ok']

      imported = extract_viari_products(result['data'])
      merged = merge_entries(list(account), imported)
      saved = save!(account, merged)
      { imported_count: imported.size, catalog: saved }
    end

    def slugify(name)
      base = I18n.transliterate(name.to_s).downcase.gsub(/[^a-z0-9]+/, '-').gsub(/\A-+|-+\z/, '')
      return nil if base.blank?

      base.start_with?(TAG_PREFIX) ? base : "#{TAG_PREFIX}#{base}"
    end

    def default_entries
      DEFAULT_TOURS.map { |name| { 'name' => name, 'slug' => slugify(name), 'source' => 'default' } }
    end

    def ensure_account_labels(account, entries)
      existing = account.labels.where(title: entries.pluck('slug')).pluck(:title).to_set
      entries.each do |entry|
        next if existing.include?(entry['slug'])

        create_label_safely(account, entry['slug'], entry['name'])
      end
    end

    private

    def normalize_entries(raw_entries)
      seen = {}
      Array(raw_entries).each_with_object([]) do |entry, acc|
        normalized = normalize_single(entry)
        next unless normalized && !seen[normalized['slug']]

        seen[normalized['slug']] = true
        acc << normalized
      end
    end

    def normalize_single(entry)
      return normalize_string_entry(entry) if entry.is_a?(String)
      return nil unless entry.is_a?(Hash)

      normalize_hash_entry(entry.stringify_keys)
    end

    def normalize_string_entry(raw)
      name = raw.strip
      slug = slugify(name)
      return nil unless slug

      { 'name' => name, 'slug' => slug, 'source' => 'manual' }
    end

    def normalize_hash_entry(hash)
      name = (hash['name'] || hash['nome'] || hash['slug']).to_s.strip
      slug = slugify(hash['slug'] || name)
      return nil unless slug && name.present?

      {
        'name' => name,
        'slug' => slug,
        'source' => (hash['source'] || 'manual').to_s,
        'viari_product_id' => hash['viari_product_id'].presence
      }.compact
    end

    def extract_viari_products(data)
      extract_raw_products(data).filter_map { |product| build_viari_product_entry(product) }
    end

    def extract_raw_products(data)
      return Array(data) unless data.is_a?(Hash)

      Array(data['produtos'] || data['itens'] || data['catalogo'])
    end

    def build_viari_product_entry(product)
      return nil unless product.is_a?(Hash) && product['ativo'] != false

      name = (product['nome'] || product['name'] || product['titulo']).to_s.strip
      slug = slugify(name)
      return nil unless slug

      { 'name' => name, 'slug' => slug, 'source' => 'viari', 'viari_product_id' => product['id'].to_s.presence }.compact
    end

    def merge_entries(existing, imported)
      by_slug = existing.index_by { |item| item['slug'] }
      imported.each do |item|
        by_slug[item['slug']] = (by_slug[item['slug']] || {}).merge(item)
      end
      by_slug.values
    end

    def create_label_safely(account, slug, display_name)
      account.labels.create!(title: slug, description: display_name, color: LABEL_COLOR, show_on_sidebar: false)
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      nil
    end
  end
end
