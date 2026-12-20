class Psr::AttributionBackfill::RemoteEnricher
  Outcome = Data.define(:status, :attributes)

  def initialize(config:, client: Psr::TrackClient.new)
    @config = config
    @client = client
    @ref_cache = {}
    @ad_cache = {}
    @consecutive_failures = 0
    @circuit_open = false
  end

  def enabled?
    @config[:enrich_remote] && @client.enabled? && !@circuit_open
  end

  def circuit_open?
    @circuit_open
  end

  def enrich(candidate:, conversation:)
    payload = candidate.remote_payload
    return Outcome.new(status: :skipped, attributes: {}) if payload.nil?
    return Outcome.new(status: :circuit_open, attributes: {}) if @circuit_open
    return Outcome.new(status: :disabled, attributes: {}) unless enabled?

    case payload[:type]
    when :ref_code then enrich_ref_code(payload, conversation)
    when :ad_payload then enrich_ad_payload(payload, candidate.attributes)
    else Outcome.new(status: :skipped, attributes: {})
    end
  end

  private

  def enrich_ref_code(payload, conversation)
    code = payload[:code]
    response = fetch_cached(@ref_cache, code) { @client.ref_code(code) }
    return Outcome.new(status: :error, attributes: {}) if response == :error || !response.is_a?(Hash)
    return ref_code_not_found_outcome if response['found'] == false
    return Outcome.new(status: :error, attributes: {}) unless response['found'] == true

    Outcome.new(status: :hit, attributes: build_ref_code_attributes(code, response, payload[:message_at], conversation))
  end

  def enrich_ad_payload(payload, base_attributes)
    cache_key = [payload[:ad_payload]['sourceId'], payload[:ad_payload]['sourceUrl'], payload[:text]]
    response = fetch_cached(@ad_cache, cache_key) { @client.ad_enrichment(payload[:ad_payload], text: payload[:text]) }
    return Outcome.new(status: :error, attributes: {}) if response == :error || !response.is_a?(Hash)
    return ad_not_found_outcome unless response['matched'] == true

    Outcome.new(status: :hit, attributes: build_ad_attributes(base_attributes, response))
  end

  def fetch_cached(cache, key)
    return cache[key] if cache.key?(key)

    throttle!
    response = yield
    @consecutive_failures = 0
    cache[key] = response
  rescue Psr::TrackClient::ConnectionError => e
    handle_connection_error(e)
    :error
  end

  def throttle!
    return unless @config[:sleep_ms].positive?

    sleep(@config[:sleep_ms] / 1000.0)
  end

  def handle_connection_error(error)
    @consecutive_failures += 1
    Rails.logger.warn("PSR attribution backfill remote enrichment failed (#{error.class}: #{error.message})")
    return unless @consecutive_failures >= @config[:max_remote_failures]

    @circuit_open = true
    Rails.logger.warn("PSR attribution backfill opened track_psr circuit breaker after #{@consecutive_failures} consecutive errors")
  end

  def ref_code_not_found_outcome
    Outcome.new(status: :miss, attributes: { evidence: { 'track_psr_checked' => true, 'ref_code_verified' => false } })
  end

  def ad_not_found_outcome
    Outcome.new(status: :miss, attributes: { evidence: { 'track_psr_checked' => true } })
  end

  def build_ref_code_attributes(code, response, message_at, conversation)
    Psr::RefCodeAttributesBuilder.build(
      code: code,
      response: response,
      message_at: message_at || conversation.created_at,
      extra_evidence: { 'backfill' => true }
    )
  end

  def build_ad_attributes(base_attributes, response)
    {
      origin_channel: 'meta_ads',
      utm_source: response['source'].presence || base_attributes[:utm_source],
      utm_medium: response['medium'].presence || base_attributes[:utm_medium],
      utm_campaign: response['campaign'].presence || base_attributes[:utm_campaign],
      utm_content: response['content'].presence || base_attributes[:utm_content],
      passeio: response['target_category'].presence || base_attributes[:passeio],
      clicked_at: response['clicked_at'].presence,
      evidence: ad_evidence(response)
    }.compact
  end

  def ad_evidence(response)
    {
      'layer' => 'ad_payload',
      'url_rule' => response['url_rule'],
      'text_rule' => response['text_rule'],
      'track_psr_checked' => true,
      'backfill' => true
    }.compact
  end
end
