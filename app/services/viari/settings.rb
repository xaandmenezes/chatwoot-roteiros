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

  def public_settings
    current = entry || {}
    current.slice('origin', 'namespace', 'actors').merge(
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
    config = input.slice('origin', 'namespace', 'actors')
    raise ArgumentError unless origins.include?(config['origin'])
    config['api_key'] = input['api_key'].presence || old['api_key']
    raise ArgumentError if config['origin'] != old['origin'] && old.present? && input['api_key'].blank?
    actors = config.fetch('actors')
    raise ArgumentError unless actors.is_a?(Hash) && actors.values.all? { |id| UUID.match?(id.to_s) }
    raise ArgumentError unless actors.keys.all? { |id| /\A[1-9]\d*\z/.match?(id) } &&
                               @account.account_users.where(user_id: actors.keys).count == actors.size

    raise ArgumentError if actors.empty?

    normalized_tags = normalize_event_tags(input['event_tags'])
    config['event_tags'] = normalized_tags if normalized_tags.present?

    connection = Viari::Client.new(Viari::Configuration.new(config), actors.values.first)
    status, result = connection.get('capacidades')
    raise ArgumentError unless status == 200 && TENANT_ID.match?(result.dig('data', 'tenantId').to_s)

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
    resolved_key = api_key.presence || old['api_key']
    raise ArgumentError if resolved_key.blank?

    resolved_namespace = namespace.to_s.strip.presence || old['namespace'].presence || 'lookup'
    config = Viari::Configuration.new(
      'origin' => resolved_origin,
      'api_key' => resolved_key,
      'namespace' => resolved_namespace,
      'actors' => old['actors'].is_a?(Hash) ? old['actors'] : {}
    )
    status, result = Viari::Client.new(config, nil).get('usuarios_tenant')
    tenant_id = result.dig('data', 'tenantId').to_s
    raise ArgumentError unless status == 200 && result['ok'] && TENANT_ID.match?(tenant_id)

    final_namespace = namespace.to_s.strip.presence || old['namespace'].presence || tenant_id
    persisted = {
      'origin' => resolved_origin,
      'namespace' => final_namespace,
      'actors' => old['actors'].is_a?(Hash) ? old['actors'] : {},
      'encrypted_key' => encryptor.encrypt_and_sign(resolved_key, purpose: purpose)
    }
    persisted['event_tags'] = old['event_tags'] if old['event_tags'].is_a?(Hash) && old['event_tags'].present?

    @account.with_lock do
      persist(persisted) if @account.internal_attributes[KEY] == prior
    end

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
    @account.account_users.includes(:user).filter_map do |au|
      next unless au.user

      { 'id' => au.user.id.to_s, 'name' => au.user.name, 'email' => au.user.email, 'role' => au.role }
    end.sort_by { |agent| agent['name'].to_s.downcase }
  end

  def fetch_viari_users(current)
    return [] if current['api_key'].blank? || current['origin'].blank?

    config = Viari::Configuration.new(current)
    status, result = Viari::Client.new(config, nil).get('usuarios_tenant')
    return Array(result.dig('data', 'usuarios')) if status == 200 && result['ok']

    actor = current.dig('actors')&.values&.first
    return [] if actor.blank?

    status, result = Viari::Client.new(config, actor).get('usuarios')
    return [] unless status == 200 && result['ok']

    Array(result.dig('data', 'usuarios'))
  rescue StandardError
    []
  end

  def normalize_event_tags(raw)
    return {} unless raw.is_a?(Hash)

    raw.slice(*Viari::CommercialEventSync::EVENTS).each_with_object({}) do |(key, value), acc|
      normalized = value.to_s.strip.downcase.gsub(/\s+/, '-')
      acc[key] = normalized if normalized.present?
    end
  end
end
