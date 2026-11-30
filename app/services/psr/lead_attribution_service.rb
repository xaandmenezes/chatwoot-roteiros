class Psr::LeadAttributionService
  MAX_STRING_LENGTH = 500
  DEFS_CACHE_TTL = 1.day.to_i
  CHANNEL_LABELS = {
    'meta_ads' => 'meta-ads',
    'tracked_link' => 'link-rastreado'
  }.freeze

  CONTACT_DEFINITIONS = {
    'lead_origin_channel' => { display_name: 'Canal de Origem (Lead)', display_type: :text },
    'lead_origin_source' => { display_name: 'Fonte de Origem (Lead)', display_type: :text },
    'lead_origin_medium' => { display_name: 'Midia de Origem (Lead)', display_type: :text },
    'lead_origin_campaign' => { display_name: 'Campanha de Origem (Lead)', display_type: :text },
    'lead_origin_content' => { display_name: 'Conteudo de Origem (Lead)', display_type: :text },
    'lead_ctwa_clid' => { display_name: 'CTWA Click ID (Lead)', display_type: :text },
    'lead_ad_id' => { display_name: 'ID do Anuncio (Lead)', display_type: :text },
    'lead_ad_url' => { display_name: 'URL do Anuncio (Lead)', display_type: :link },
    'lead_ref_code' => { display_name: 'Codigo de Rastreio (Lead)', display_type: :text },
    'lead_first_touch_at' => { display_name: 'Primeiro Contato em (Lead)', display_type: :text }
  }.freeze

  CONVERSATION_DEFINITIONS = {
    'session_origin_channel' => { display_name: 'Canal de Origem (Sessao)', display_type: :text },
    'session_origin_source' => { display_name: 'Fonte de Origem (Sessao)', display_type: :text },
    'session_origin_medium' => { display_name: 'Midia de Origem (Sessao)', display_type: :text },
    'session_origin_campaign' => { display_name: 'Campanha de Origem (Sessao)', display_type: :text },
    'session_origin_content' => { display_name: 'Conteudo de Origem (Sessao)', display_type: :text },
    'session_ctwa_clid' => { display_name: 'CTWA Click ID (Sessao)', display_type: :text },
    'session_ad_id' => { display_name: 'ID do Anuncio (Sessao)', display_type: :text },
    'session_ref_code' => { display_name: 'Codigo de Rastreio (Sessao)', display_type: :text }
  }.freeze

  def initialize(contact:, attribution:, conversation: nil, message: nil, referral: nil)
    @contact = contact || conversation&.contact
    @conversation = conversation
    @account = @contact&.account || @conversation&.account
    @message = message
    @attribution = attribution.to_h.stringify_keys
    @referral = referral.is_a?(Hash) ? referral.deep_stringify_keys : nil
  end

  def perform
    return false unless @account && @contact && @attribution['origin_channel'].present?

    ensure_custom_attribute_definitions!
    label_title = CHANNEL_LABELS[@attribution['origin_channel']]
    ensure_account_label(label_title) if label_title

    apply_contact_attribution!(label_title)
    apply_conversation_attribution!(label_title)
    apply_message_referral!
    true
  end

  private

  def ensure_custom_attribute_definitions!
    cache_key = "PSR_ATTRIBUTION_DEFS:#{@account.id}:v1"
    return if cached_definitions_present?(cache_key)

    existing = @account.custom_attribute_definitions
                       .where(attribute_model: %i[contact_attribute conversation_attribute])
                       .pluck(:attribute_model, :attribute_key)
                       .to_set

    create_missing_definitions('contact_attribute', CONTACT_DEFINITIONS, existing)
    create_missing_definitions('conversation_attribute', CONVERSATION_DEFINITIONS, existing)
    mark_definitions_cached(cache_key)
  end

  def create_missing_definitions(model_name, definitions, existing)
    definitions.each do |key, metadata|
      next if existing.include?([model_name, key])

      create_definition(model_name, key, metadata)
    end
  end

  def create_definition(model_name, key, metadata)
    @account.custom_attribute_definitions.create!(
      attribute_model: model_name,
      attribute_key: key,
      attribute_display_name: metadata[:display_name],
      attribute_display_type: metadata[:display_type]
    )
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    nil
  end

  def cached_definitions_present?(cache_key)
    Redis::Alfred.get(cache_key) == '1'
  rescue Redis::BaseError, ConnectionPool::TimeoutError
    false
  end

  def mark_definitions_cached(cache_key)
    Redis::Alfred.set(cache_key, '1', ex: DEFS_CACHE_TTL)
  rescue Redis::BaseError, ConnectionPool::TimeoutError
    nil
  end

  def ensure_account_label(title)
    @account.labels.find_or_create_by!(title: title) do |label|
      label.show_on_sidebar = true
    end
  rescue ActiveRecord::RecordInvalid => e
    raise unless e.record.errors.added?(:title, :taken, value: title)

    @account.labels.find_by!(title: title)
  rescue ActiveRecord::RecordNotUnique
    @account.labels.find_by!(title: title)
  end

  def apply_contact_attribution!(label_title)
    lead_attrs = build_scoped_attributes('lead', CONTACT_DEFINITIONS.keys, 'first_touch_at' => 'touched_at')
    return if lead_attrs['lead_origin_channel'].blank?

    @contact.with_lock do
      attrs = @contact.custom_attributes || {}
      return if attrs['lead_origin_channel'].present?

      @contact.custom_attributes = attrs.merge(lead_attrs)
      @contact.save!
      @contact.add_labels([label_title]) if label_title && @contact.label_list.exclude?(label_title)
    end
  end

  def apply_conversation_attribution!(label_title)
    return unless @conversation

    session_attrs = build_scoped_attributes('session', CONVERSATION_DEFINITIONS.keys)
    Conversation.transaction do
      locked_conversation = Conversation.lock.find(@conversation.id)
      update_conversation_attributes!(locked_conversation, session_attrs)
      add_label_if_missing(locked_conversation, label_title)
    end
  end

  def update_conversation_attributes!(conversation, session_attrs)
    attrs = conversation.custom_attributes || {}
    unless same_session_attribution?(attrs, session_attrs)
      conversation.custom_attributes = attrs.except(*CONVERSATION_DEFINITIONS.keys).merge(session_attrs)
    end

    additional = conversation.additional_attributes || {}
    conversation.additional_attributes = additional.merge('referral' => @referral) if @referral.present? && additional['referral'].blank?
    conversation.save! if conversation.changed?
  end

  def add_label_if_missing(record, label_title)
    record.add_labels([label_title]) if label_title && record.label_list.exclude?(label_title)
  end

  def apply_message_referral!
    return unless @message && @referral.present?

    @message.with_lock do
      attrs = @message.content_attributes || {}
      return if attrs['referral'].present?

      @message.content_attributes = attrs.merge('referral' => @referral)
      @message.save!
    end
  end

  def build_scoped_attributes(prefix, target_keys, aliases = {})
    target_keys.each_with_object({}) do |target_key, result|
      source_suffix = target_key.delete_prefix("#{prefix}_")
      source_key = aliases.fetch(source_suffix, source_suffix)
      value = truncate_value(@attribution[source_key])
      result[target_key] = value if value.present?
    end
  end

  def same_session_attribution?(current_attrs, new_attrs)
    return false if current_attrs['session_origin_channel'].blank?
    return false unless current_attrs['session_origin_channel'] == new_attrs['session_origin_channel']

    touch_keys = %w[session_ad_id session_ref_code session_ctwa_clid]
    return matching_values?(current_attrs, new_attrs, touch_keys) if any_present?(current_attrs, new_attrs, touch_keys)

    matching_values?(current_attrs, new_attrs, %w[session_origin_source session_origin_campaign session_origin_content])
  end

  def any_present?(current_attrs, new_attrs, keys)
    keys.any? { |key| current_attrs[key].present? || new_attrs[key].present? }
  end

  def matching_values?(current_attrs, new_attrs, keys)
    keys.all? { |key| current_attrs[key].to_s == new_attrs[key].to_s }
  end

  def truncate_value(value)
    return if value.blank?

    value.to_s.strip.slice(0, MAX_STRING_LENGTH)
  end
end
