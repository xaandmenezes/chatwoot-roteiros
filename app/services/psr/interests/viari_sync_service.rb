class Psr::Interests::ViariSyncService
  MARKER_PREFIX = '[Interesses Chatwoot:'.freeze

  def initialize(conversation:, user:)
    @conversation = conversation
    @account = conversation.account
    @contact = conversation.contact
    @user = user
  end

  def sync(tags: nil)
    config = Viari::Configuration.for(@account)
    return { synced: false, reason: 'viari_not_configured' } unless config

    customer_id = find_linked_customer_id(config)
    return { synced: false, reason: 'customer_not_linked' } unless customer_id

    selected = tags.nil? ? Psr::Interests::TagApplier.new(@conversation).current_interest_tags : Array(tags)
    return { synced: false, reason: 'no_interests' } if selected.empty?

    send_customer_update(config, customer_id, selected)
  end

  private

  def find_linked_customer_id(config)
    Viari::ContactBinding.new(@contact, config.binding_scope(config.namespace)).customer_id
  end

  def send_customer_update(config, customer_id, tags)
    client = Viari::Client.new(config, config.actor_for(@user))
    display_names = resolve_display_names(tags)
    payload = {
      clienteId: customer_id,
      dados: {
        nome: @contact.name.presence || 'Cliente Chatwoot',
        observacoes: build_observations(display_names)
      }
    }
    status, response = client.post('cliente_editar', payload, SecureRandom.uuid)
    return { synced: true, viari_customer_id: customer_id, interests: display_names } if status < 300 && response['ok']

    { synced: false, reason: 'viari_rejected', error: response.dig('error', 'mensagem') }
  rescue Viari::Client::Unavailable
    { synced: false, reason: 'viari_unavailable' }
  end

  def resolve_display_names(tags)
    catalog_by_slug = Psr::Interests::CatalogService.list(@account).index_by { |item| item['slug'] }
    tags.map { |slug| catalog_by_slug.dig(slug, 'name') || slug.delete_prefix(Psr::Interests::CatalogService::TAG_PREFIX).tr('-', ' ').titleize }
  end

  def build_observations(display_names)
    "#{MARKER_PREFIX} #{display_names.join(', ')}]"
  end
end
