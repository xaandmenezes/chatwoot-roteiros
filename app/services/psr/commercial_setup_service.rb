class Psr::CommercialSetupService
  TEMPERATURE_ATTRIBUTE_KEY = 'temperatura_lead'.freeze
  TEMPERATURE_DISPLAY_NAME = 'Temperatura do Lead'.freeze
  TEMPERATURE_VALUES = ['morno', 'quente', 'muito quente'].freeze
  TEMP_DEF_CACHE_TTL = 1.day.to_i

  DEFAULT_FUNNEL_STAGES = [
    { name: 'Novo Lead', slug: 'novo-lead', role: 'lead', position: 0, color: '#3B82F6' },
    { name: 'Sondagem', slug: 'sondagem', role: 'other', position: 1, color: '#5B5BD6' },
    { name: 'Negociação', slug: 'negociacao', role: 'open_quote', position: 2, color: '#F59E0B' },
    { name: 'Venda / Aguardando Pagamento', slug: 'venda-aguardando-pagamento', role: 'converted', position: 3, color: '#14B8A6' }
  ].freeze

  SALES_TEAM_ALIASES = %w[atendimento/vendas atendimento vendas comercial].freeze
  POST_SALE_TEAM_ALIASES = ['pós-venda', 'pos-venda', 'pos_venda', 'pós venda', 'pos venda'].freeze

  class << self
    def ensure_temperature_definition!(account)
      return nil if account.blank?

      cache_key = temperature_cache_key(account)
      return true if cached_temperature_definition?(cache_key)

      definition = find_or_create_temperature_definition!(account)
      sync_canonical_temperature_values!(definition)
      mark_temperature_definition_cached(cache_key)
      definition
    end

    def ensure_default_funnel_stages!(account)
      return [] if account.blank?
      return account.psr_funnel_stages.ordered if stages_already_seeded_or_present?(account)

      account.with_lock do
        return account.psr_funnel_stages.ordered if stages_already_seeded_or_present?(account)

        DEFAULT_FUNNEL_STAGES.each do |stage_attrs|
          create_default_stage!(account, stage_attrs)
        end

        mark_funnel_stages_seeded!(account)
      end

      account.psr_funnel_stages.ordered
    end

    def ensure_for_account!(account)
      return nil if account.blank?

      ensure_temperature_definition!(account)
      ensure_default_funnel_stages!(account)
    end

    def aligned_teams(account)
      return { sales: nil, post_sale: nil } if account.blank?

      teams = account.teams.order(:id).to_a
      sales_aliases = normalized_aliases(SALES_TEAM_ALIASES)
      post_sale_aliases = normalized_aliases(POST_SALE_TEAM_ALIASES)

      {
        sales: find_matching_team(teams, sales_aliases),
        post_sale: find_matching_team(teams, post_sale_aliases)
      }
    end

    def ensure_teams!(account)
      return { sales: nil, post_sale: nil } if account.blank?

      current = aligned_teams(account)
      find_or_create_team!(account, 'atendimento/vendas') if current[:sales].blank?
      find_or_create_team!(account, 'pós-venda') if current[:post_sale].blank?
      aligned_teams(account)
    end

    private

    def temperature_cache_key(account)
      "PSR_TEMP_DEF:#{account.id}:v1"
    end

    def cached_temperature_definition?(cache_key)
      Redis::Alfred.get(cache_key) == '1'
    rescue Redis::BaseError, ConnectionPool::TimeoutError
      false
    end

    def mark_temperature_definition_cached(cache_key)
      Redis::Alfred.set(cache_key, '1', ex: TEMP_DEF_CACHE_TTL)
    rescue Redis::BaseError, ConnectionPool::TimeoutError
      nil
    end

    def find_or_create_temperature_definition!(account)
      definition = find_temperature_definition(account)
      return definition if definition.present?

      account.custom_attribute_definitions.create!(
        attribute_model: :conversation_attribute,
        attribute_key: TEMPERATURE_ATTRIBUTE_KEY,
        attribute_display_name: TEMPERATURE_DISPLAY_NAME,
        attribute_display_type: :list,
        attribute_values: TEMPERATURE_VALUES.dup
      )
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      find_temperature_definition(account) || raise(e)
    end

    def find_temperature_definition(account)
      account.custom_attribute_definitions.find_by(
        attribute_model: :conversation_attribute,
        attribute_key: TEMPERATURE_ATTRIBUTE_KEY
      )
    end

    def sync_canonical_temperature_values!(definition)
      return if definition.blank? || !definition.list?

      current_values = Array(definition.attribute_values).map(&:to_s)
      missing_values = TEMPERATURE_VALUES - current_values
      return if missing_values.empty?

      definition.update!(attribute_values: current_values + missing_values)
    end

    def stages_already_seeded_or_present?(account)
      seeded = ActiveModel::Type::Boolean.new.cast(account.internal_attributes&.dig('psr_commercial_funnel_seeded'))
      seeded || account.psr_funnel_stages.exists?
    end

    def create_default_stage!(account, stage_attrs)
      account.psr_funnel_stages.create!(stage_attrs)
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      account.psr_funnel_stages.find_by(slug: stage_attrs[:slug]) || raise(e)
    end

    def mark_funnel_stages_seeded!(account)
      attrs = (account.internal_attributes || {}).merge('psr_commercial_funnel_seeded' => true)
      account.update!(internal_attributes: attrs)
    end

    def normalized_aliases(aliases)
      aliases.map { |alias_name| normalize_team_name(alias_name) }.to_set
    end

    def find_matching_team(teams, alias_set)
      teams.find { |team| alias_set.include?(normalize_team_name(team.name)) }
    end

    def normalize_team_name(name)
      I18n.transliterate(name.to_s).strip.downcase
    end

    def find_or_create_team!(account, name)
      account.teams.find_or_create_by!(name: name)
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      account.teams.find_by(name: name)
    end
  end
end
