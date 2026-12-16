class Viari::Settings
  KEY = 'viari_integration'.freeze
  UUID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
  TENANT_ID = /\A[0-9a-zA-Z_-]{1,64}\z/

  def initialize(account)
    @account = account
  end

  def entry
    stored = @account.internal_attributes[KEY]
    return bootstrap if stored.nil?
    return if stored['disabled']

    stored.except('encrypted_key').merge('api_key' => encryptor.decrypt_and_verify(stored.fetch('encrypted_key'), purpose: purpose))
  end

  def origins
    (ENV.fetch('VIARI_CHATWOOT_ALLOWED_ORIGINS', '').split(',').map(&:strip) + [bootstrap&.fetch('origin', nil)]).compact.uniq
  end

  def event_tags
    stored = entry&.dig('event_tags')
    return {} unless stored.is_a?(Hash)

    stored.slice(*Viari::CommercialEventSync::EVENTS)
  end

  def post_sale_team_id
    raw = entry&.dig('post_sale_team_id')
    value = Integer(raw.to_s, 10, exception: false)
    value if value&.positive?
  end

  def public_settings
    current = entry || {}
    current.slice('origin', 'namespace', 'actors', 'post_sale_team_id').merge(
      'origins' => origins,
      'has_key' => current['api_key'].present?,
      'event_tags' => Viari::CommercialEventSync.resolved_tags(@account),
      'chatwoot_agents' => chatwoot_agents,
      'viari_users' => fetch_viari_users(current)
    )
  end

  def save(input)
    prior = @account.internal_attributes[KEY]
    old = entry || {}
    config = build_validated_config(input, old)
    verify_viari_capacidades!(config)

    config['encrypted_key'] = encryptor.encrypt_and_sign(config.delete('api_key'), purpose: purpose)
    @account.with_lock do
      raise ArgumentError unless @account.internal_attributes[KEY] == prior

      persist(config)
    end
  end

  def fetch_users_for(origin:, api_key: nil, namespace: nil)
    resolved_origin = origin.to_s.strip
    raise ArgumentError unless origins.include?(resolved_origin)

    prior = @account.internal_attributes[KEY]
    old = entry || {}
    resolved_key = resolve_api_key!(api_key, old)
    tenant_id, result = lookup_viari_tenant_users!(resolved_origin, resolved_key, namespace, old)
    final_namespace = namespace.to_s.strip.presence || old['namespace'].presence || tenant_id
    persist_lookup_config(prior, old, resolved_origin, final_namespace, resolved_key)

    {
      'tenant_id' => tenant_id,
      'namespace' => final_namespace,
      'has_key' => true,
      'viari_users' => Array(result.dig('data', 'usuarios'))
    }
  end

  def disable
    @account.with_lock { persist({ 'disabled' => true }) }
  end

  private

  def persist(value)
    @account.update!(internal_attributes: @account.internal_attributes.merge(KEY => value))
  end

  def normalize_post_sale_team_id(raw)
    return nil if raw.blank?

    team_id = Integer(raw.to_s, 10, exception: false)
    raise ArgumentError unless team_id&.positive? && @account.teams.exists?(id: team_id)

    team_id
  end

  def build_validated_config(input, old)
    config = input.slice('origin', 'namespace', 'actors')
    validate_origin_and_key!(config, input, old)
    validate_actors!(config.fetch('actors'))
    apply_optional_config!(config, input, old)
    config
  end

  def validate_origin_and_key!(config, input, old)
    raise ArgumentError unless origins.include?(config['origin'])

    config['api_key'] = input['api_key'].presence || old['api_key']
    raise ArgumentError if config['origin'] != old['origin'] && old.present? && input['api_key'].blank?
  end

  def validate_actors!(actors)
    raise ArgumentError unless valid_actor_entries?(actors)
    raise ArgumentError unless @account.account_users.where(user_id: actors.keys).count == actors.size
  end

  def valid_actor_entries?(actors)
    actors.is_a?(Hash) && actors.any? &&
      actors.all? { |user_id, actor_uuid| /\A[1-9]\d*\z/.match?(user_id) && UUID.match?(actor_uuid.to_s) }
  end

  def apply_optional_config!(config, input, old)
    normalized_tags = normalize_event_tags(input['event_tags'])
    config['event_tags'] = normalized_tags if normalized_tags.present?

    raw_team_id = input.key?('post_sale_team_id') ? input['post_sale_team_id'] : old['post_sale_team_id']
    resolved_team_id = normalize_post_sale_team_id(raw_team_id)
    config['post_sale_team_id'] = resolved_team_id if resolved_team_id.present?
  end

  def verify_viari_capacidades!(config)
    connection = Viari::Client.new(Viari::Configuration.new(config), config.fetch('actors').values.first)
    status, result = connection.get('capacidades')
    raise ArgumentError unless status == 200 && TENANT_ID.match?(result.dig('data', 'tenantId').to_s)
  end

  def resolve_api_key!(api_key, old)
    api_key.presence || old['api_key'].presence || raise(ArgumentError)
  end

  def lookup_viari_tenant_users!(origin, api_key, namespace, old)
    resolved_namespace = namespace.to_s.strip.presence || old['namespace'].presence || 'lookup'
    config = Viari::Configuration.new(
      'origin' => origin, 'api_key' => api_key, 'namespace' => resolved_namespace,
      'actors' => old['actors'].is_a?(Hash) ? old['actors'] : {}
    )
    status, result = Viari::Client.new(config, nil).get('usuarios_tenant')
    tenant_id = result.dig('data', 'tenantId').to_s
    raise ArgumentError unless status == 200 && result['ok'] && TENANT_ID.match?(tenant_id)

    [tenant_id, result]
  end

  def persist_lookup_config(prior, old, origin, namespace, api_key)
    persisted = {
      'origin' => origin, 'namespace' => namespace, 'actors' => old['actors'].is_a?(Hash) ? old['actors'] : {},
      'encrypted_key' => encryptor.encrypt_and_sign(api_key, purpose: purpose)
    }
    persisted['event_tags'] = old['event_tags'] if old['event_tags'].is_a?(Hash) && old['event_tags'].present?
    persisted['post_sale_team_id'] = old['post_sale_team_id'] if old['post_sale_team_id'].present?
    @account.with_lock { persist(persisted) if @account.internal_attributes[KEY] == prior }
  end

  def bootstrap
    JSON.parse(ENV.fetch('VIARI_CHATWOOT_ACCOUNTS', '{}'))[@account.id.to_s]
  end

  def encryptor
    secret = Rails.application.key_generator.generate_key('viari api credentials', 32)
    ActiveSupport::MessageEncryptor.new(secret, cipher: 'aes-256-gcm')
  end

  def purpose
    "viari-account-#{@account.id}"
  end

  def chatwoot_agents
    agents = @account.account_users.includes(:user).filter_map do |au|
      next unless au.user

      { 'id' => au.user.id.to_s, 'name' => au.user.name, 'email' => au.user.email, 'role' => au.role }
    end
    agents.sort_by { |agent| agent['name'].to_s.downcase }
  end

  def fetch_viari_users(current)
    return [] unless current['api_key'].present? && current['origin'].present?

    config = Viari::Configuration.new(current)
    fetch_viari_users_by_endpoint(config, nil, 'usuarios_tenant') ||
      fetch_viari_users_with_actor(config, current['actors'])
  rescue StandardError
    []
  end

  def fetch_viari_users_with_actor(config, actors)
    actor = actors.is_a?(Hash) ? actors.values.first : nil
    actor.present? ? (fetch_viari_users_by_endpoint(config, actor, 'usuarios') || []) : []
  end

  def fetch_viari_users_by_endpoint(config, actor, endpoint)
    status, result = Viari::Client.new(config, actor).get(endpoint)
    return nil unless status == 200 && result['ok']

    Array(result.dig('data', 'usuarios'))
  end

  def normalize_event_tags(raw)
    return {} unless raw.is_a?(Hash)

    raw.slice(*Viari::CommercialEventSync::EVENTS).each_with_object({}) do |(key, value), acc|
      normalized = value.to_s.strip.downcase.gsub(/\s+/, '-')
      acc[key] = normalized if normalized.present?
    end
  end
end
