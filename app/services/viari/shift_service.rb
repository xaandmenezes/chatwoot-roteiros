class Viari::ShiftService
  CACHE_TTL = 5.minutes.to_i
  CACHE_PREFIX = 'PSR_VIARI_SHIFT'.freeze
  TIME_ZONE = 'America/Bahia'.freeze

  def initialize(account:, user: nil)
    @account = account
    @user = user
  end

  def self.current_shift_metadata(account:, user: nil)
    return {} if account.blank?

    data = new(account: account, user: user).fetch_current
    attendant = data[:plantonista_atual]
    return {} unless data[:available] && attendant.present?

    {
      'shift_name' => attendant[:turno_nome],
      'shift_window' => format_window(attendant[:hora_inicio], attendant[:hora_fim]),
      'shift_attendant_name' => attendant[:chatwoot_agent_name] || attendant[:nome],
      'shift_attendant_id' => attendant[:chatwoot_agent_id]
    }.compact
  rescue StandardError
    {}
  end

  def self.format_window(start_time, end_time)
    return nil if start_time.blank? || end_time.blank?

    "#{start_time}-#{end_time}"
  end

  def fetch_current(date: nil, hour: nil, skip_cache: false)
    config = Viari::Configuration.for(@account)
    return unavailable_response('not_configured') unless config

    local_now = Time.current.in_time_zone(TIME_ZONE)
    target_date = date.presence || local_now.strftime('%Y-%m-%d')
    target_hour = hour.presence || local_now.strftime('%H:%M')

    raw = fetch_from_cache_or_viari(config, target_date, target_hour, skip_cache: skip_cache)
    return unavailable_response('unavailable') unless raw.is_a?(Hash)

    format_response(raw)
  end

  private

  def fetch_from_cache_or_viari(config, target_date, target_hour, skip_cache:)
    key = cache_key(target_date, target_hour)
    cached = skip_cache ? nil : read_cache(key)
    return cached if cached

    data = fetch_remote_shift(config, target_date, target_hour)
    write_cache(key, data) if data
    data
  end

  def fetch_remote_shift(config, target_date, target_hour)
    actor = resolve_actor(config)
    return nil if actor.blank?

    status, result = Viari::Client.new(config, actor).get('escala_dia', { data: target_date, hora: target_hour })
    return result['data'] if status < 300 && result['ok'] && result['data'].is_a?(Hash)

    nil
  rescue Viari::Client::Unavailable, StandardError
    nil
  end

  def resolve_actor(config)
    return config.actor_for(@user) if @user.present? && config.actor_for(@user).present?

    actors = Viari::Settings.new(@account).entry&.dig('actors')
    actors.is_a?(Hash) ? actors.values.first : nil
  end

  def format_response(data)
    chatwoot_by_viari = reverse_actor_map
    agents_by_id = @account.users.where(id: chatwoot_by_viari.values).index_by(&:id)
    plantonistas = Array(data['plantonistas']).map { |item| enrich_attendant(item, chatwoot_by_viari, agents_by_id) }
    atual = data['plantonistaAtual'] ? enrich_attendant(data['plantonistaAtual'], chatwoot_by_viari, agents_by_id) : nil

    {
      available: true,
      data: data['data'],
      hora_atual: data['horaAtual'],
      turnos: Array(data['turnos']),
      plantonistas: plantonistas,
      plantonista_atual: atual
    }
  end

  def enrich_attendant(item, chatwoot_by_viari, agents_by_id)
    viari_user_id = item['usuarioId'].to_s.presence
    cw_id = viari_user_id ? chatwoot_by_viari[viari_user_id] : nil
    cw_agent = cw_id ? agents_by_id[cw_id] : nil

    {
      colaborador_id: item['colaboradorId'],
      viari_user_id: viari_user_id,
      nome: item['nome'],
      cargo: item['cargo'],
      tipo: item['tipo'],
      turno_nome: item['turnoNome'],
      turno_sigla: item['turnoSigla'],
      hora_inicio: item['horaInicio'],
      hora_fim: item['horaFim'],
      em_turno_agora: item['emTurnoAgora'] == true,
      chatwoot_agent_id: cw_agent&.id,
      chatwoot_agent_name: cw_agent&.name
    }
  end

  def reverse_actor_map
    actors = Viari::Settings.new(@account).entry&.dig('actors')
    return {} unless actors.is_a?(Hash)

    actors.each_with_object({}) do |(chatwoot_id, viari_id), map|
      cw_int = Integer(chatwoot_id.to_s, 10, exception: false)
      map[viari_id.to_s] = cw_int if cw_int && viari_id.present?
    end
  end

  def cache_key(target_date, target_hour)
    bucket = target_hour[0, 4]
    "#{CACHE_PREFIX}:#{@account.id}:#{target_date}:#{bucket}"
  end

  def read_cache(key)
    raw = Redis::Alfred.get(key)
    raw.present? ? JSON.parse(raw) : nil
  rescue StandardError
    nil
  end

  def write_cache(key, payload)
    Redis::Alfred.set(key, payload.to_json, ex: CACHE_TTL)
  rescue StandardError
    nil
  end

  def unavailable_response(reason)
    { available: false, reason: reason, turnos: [], plantonistas: [], plantonista_atual: nil }
  end
end
