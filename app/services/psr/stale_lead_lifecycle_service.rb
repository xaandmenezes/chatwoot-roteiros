class Psr::StaleLeadLifecycleService
  DEFAULT_MIGRATION_DAYS = 7
  DEFAULT_AUTO_CLOSE_DAYS = 30
  INACTIVE_LABEL = 'inativo-pos-venda'.freeze
  INACTIVE_LABEL_COLOR = '#F97316'.freeze
  MIGRATED_AT_KEY = 'psr_inactive_migrated_at'.freeze
  AUTO_CLOSED_AT_KEY = 'psr_inactive_auto_closed_at'.freeze
  PROTECTED_LABEL_PATTERNS = %w[pago pagamento reserva viari-os].freeze

  def initialize(account:, now: Time.current, migration_days: nil, auto_close_days: nil)
    @account = account
    @now = now
    @migration_days = migration_days || self.class.migration_days
    @auto_close_days = auto_close_days || self.class.auto_close_days
  end

  class << self
    def enabled?
      ENV.fetch('PSR_STALE_LEAD_LIFECYCLE_ENABLED', 'true').to_s.downcase != 'false'
    end

    def migration_days
      parse_positive_int(ENV.fetch('PSR_STALE_LEAD_MIGRATION_DAYS', nil), DEFAULT_MIGRATION_DAYS)
    end

    def auto_close_days
      parse_positive_int(ENV.fetch('PSR_STALE_LEAD_AUTO_CLOSE_DAYS', nil), DEFAULT_AUTO_CLOSE_DAYS)
    end

    private

    def parse_positive_int(raw, fallback)
      value = Integer(raw.to_s, 10, exception: false)
      value&.positive? ? value : fallback
    end
  end

  def perform(limit: 200)
    return { migrated: 0, auto_closed: 0 } unless self.class.enabled? && @account.present?

    teams = Psr::CommercialSetupService.aligned_teams(@account)
    sales_team = teams[:sales]
    post_sale_team = resolve_post_sale_team(teams[:post_sale])
    return { migrated: 0, auto_closed: 0 } if sales_team.blank? || post_sale_team.blank?

    {
      migrated: migrate_stale_sales_leads(sales_team, post_sale_team, limit),
      auto_closed: auto_close_inactive_leads(post_sale_team, limit)
    }
  end

  private

  def resolve_post_sale_team(aligned_post_sale)
    raw = Viari::Settings.new(@account).entry&.dig('post_sale_team_id')
    configured_id = Integer(raw.to_s, 10, exception: false)
    return @account.teams.find_by(id: configured_id) || aligned_post_sale if configured_id&.positive?

    aligned_post_sale
  end

  def migrate_stale_sales_leads(sales_team, post_sale_team, limit)
    cutoff = @now - @migration_days.days
    candidates = stale_candidates(team_id: sales_team.id, cutoff: cutoff, limit: limit)
    return 0 if candidates.empty?

    ensure_inactive_label!
    migrated = 0

    candidates.each do |conversation|
      next if protected_lead?(conversation)
      next if recent_customer_reply?(conversation, cutoff)

      migrated += 1 if migrate_conversation!(conversation, post_sale_team)
    end

    migrated
  end

  def auto_close_inactive_leads(post_sale_team, limit)
    cutoff = @now - @auto_close_days.days
    candidates = stale_candidates(team_id: post_sale_team.id, cutoff: cutoff, limit: limit)
    closed = 0

    candidates.each do |conversation|
      next unless inactive_lead?(conversation)
      next if protected_lead?(conversation)
      next if recent_customer_reply?(conversation, cutoff)

      closed += 1 if close_conversation!(conversation)
    end

    closed
  end

  def stale_candidates(team_id:, cutoff:, limit:)
    groups = Ryze::GroupConversations.scope(@account)
    @account.conversations.open
            .where(team_id: team_id)
            .where(last_activity_at: ..cutoff)
            .without_dormant_umbler_imports
            .where.not(id: groups.select(:id))
            .includes(:taggings)
            .reorder(last_activity_at: :asc, id: :asc)
            .limit(limit)
            .to_a
  end

  def protected_lead?(conversation)
    return true if ActiveModel::Type::Boolean.new.cast(conversation.custom_attributes&.dig('viari_follow_up_dismissed'))

    labels = conversation.cached_label_list_array.map(&:downcase)
    labels.any? { |label| PROTECTED_LABEL_PATTERNS.any? { |pattern| label.include?(pattern) } }
  end

  def inactive_lead?(conversation)
    conversation.custom_attributes&.dig(MIGRATED_AT_KEY).present? ||
      conversation.cached_label_list_array.map(&:downcase).include?(INACTIVE_LABEL)
  end

  def recent_customer_reply?(conversation, cutoff)
    conversation.messages.incoming.where(private: false).exists?(created_at: cutoff..)
  end

  def migrate_conversation!(conversation, post_sale_team)
    updated = false
    conversation.with_lock do
      next unless conversation.open? && conversation.team_id != post_sale_team.id

      attrs = (conversation.custom_attributes || {}).merge(MIGRATED_AT_KEY => @now.iso8601)
      conversation.skip_post_sale_auto_share = true
      conversation.update!(team: post_sale_team, custom_attributes: attrs)
      labels = (conversation.label_list + [INACTIVE_LABEL]).uniq
      conversation.update_labels(labels)
      updated = true
    end
    return false unless updated

    record_activity(
      conversation,
      'conversations.activity.follow_up.migrated_to_post_sale',
      team_name: post_sale_team.name,
      days: @migration_days
    )
    true
  end

  def close_conversation!(conversation)
    updated = false
    conversation.with_lock do
      next unless conversation.open?

      attrs = (conversation.custom_attributes || {}).merge(AUTO_CLOSED_AT_KEY => @now.iso8601)
      conversation.update!(status: :resolved, custom_attributes: attrs)
      updated = true
    end
    record_activity(conversation, 'conversations.activity.follow_up.auto_closed_inactive', days: @auto_close_days) if updated
    updated
  end

  def ensure_inactive_label!
    return if @account.labels.exists?(title: INACTIVE_LABEL)

    @account.labels.create!(title: INACTIVE_LABEL, color: INACTIVE_LABEL_COLOR, show_on_sidebar: true)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    nil
  end

  def record_activity(conversation, key, **params)
    content = I18n.with_locale(@account.locale || I18n.default_locale) { I18n.t(key, **params) }
    Conversations::ActivityMessageJob.perform_later(
      conversation,
      { account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: :activity, content: content }
    )
  end
end
