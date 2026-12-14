require 'json'
require 'uri'

class UmblerImport::Client
  class Error < StandardError; end
  class NotFoundError < Error; end

  class TransientError < Error
    attr_reader :retry_after

    def initialize(message = nil, retry_after: nil)
      @retry_after = retry_after
      super(message)
    end
  end

  class RateLimitError < TransientError; end

  BASE_URL = 'https://app-utalk.umbler.com/api/v1'.freeze
  CHATS_PAGE_SIZE = 50
  BULK_CHATS_PAGE_SIZE = 100
  MAX_CHATS_PAGE_SIZE = 250
  MESSAGES_PAGE_SIZE = UmblerImport::MessagePaginator::DEFAULT_TAKE
  TAGS_PAGE_SIZE = 250
  MAX_MESSAGE_PAGES = UmblerImport::MessagePaginator::DEFAULT_MAX_PAGES
  SAFE_PATH_SEGMENT = %r{\A[^/?#\s]{1,128}\z}
  ALLOWED_FILTER_MODES = %w[activity created].freeze

  def initialize(token:, organization_id: nil, request_interval_ms: 0, retry_options: {}, transport_options: {})
    @token = token.to_s.strip
    raise ArgumentError, 'UMBLER_API_TOKEN is required' if @token.blank?

    @organization_id = organization_id.to_s.strip.presence
    @transport = UmblerImport::HttpTransport.new(
      token: @token,
      timeouts: transport_options.fetch(:timeouts, {}),
      request_interval_ms: request_interval_ms,
      retry_options: retry_options,
      sleeper: transport_options[:sleeper]
    )
  end

  def organization_id
    @organization_id ||= discover_organization_id!
  end

  def channels
    @channels ||= fetch_channels
  end

  def list_chats(channel_id:, skip: 0, take: CHATS_PAGE_SIZE)
    page = list_chats_page(channel_id: channel_id, skip: skip, take: take, filter_mode: nil)
    { items: page[:items], total: page[:total] }
  end

  def list_chats_page(channel_id:, skip: 0, take: BULK_CHATS_PAGE_SIZE, filter_mode: 'activity', window: {})
    validate_segment!(channel_id, 'channel_id')
    params = build_chats_params(channel_id: channel_id, skip: skip, take: take, filter_mode: filter_mode, window: window)
    get_page_with_meta('chats', params)
  end

  def fetch_chat(chat_id)
    encoded_id = encode_segment!(chat_id, 'chat_id')
    get_json("chats/#{encoded_id}", { includeMessages: 0, includeMetadata: false })
  end

  def fetch_relative_messages(chat_id:, from_event_utc:, take: MESSAGES_PAGE_SIZE)
    encoded_id = encode_segment!(chat_id, 'chat_id')
    data = get_json(
      "chats/#{encoded_id}/relative-messages",
      { FromEventUTC: from_event_utc, Take: take, Direction: 'TakeBefore', IncludeMetadata: false },
      allow_array: true
    )
    extract_items_array(data, 'Umbler returned an invalid relative messages payload')
  end

  def fetch_all_messages(chat_id:, initial_from_utc: nil, take: MESSAGES_PAGE_SIZE, max_pages: MAX_MESSAGE_PAGES)
    UmblerImport::MessagePaginator.new(client: self, take: take, max_pages: max_pages)
                                  .fetch_all(chat_id: chat_id, initial_from_utc: initial_from_utc)
  end

  def label_catalog
    @label_catalog ||= fetch_label_catalog
  end

  private

  def build_chats_params(channel_id:, skip:, take:, filter_mode:, window:)
    params = {
      'ChatState' => 'All', 'Channels.Rule' => 'ContainsAny', 'Channels.Values' => channel_id,
      'ContactTypes' => 'DirectMessage', 'ChatOrderBy' => 'LastMessage', 'Order' => 'Desc',
      'Behavior' => 'CountAllAndGetSlice', 'Skip' => skip, 'Take' => take
    }
    return params if filter_mode.nil?

    apply_window_params!(params, filter_mode.to_s, window)
  end

  def apply_window_params!(params, filter_mode, window)
    since_at = window[:since_at]
    until_at = window[:until_at]
    case filter_mode
    when 'activity'
      params['ChatOrderBy'] = 'LastMessage'
      if since_at
        params['RelativeStartFromEventUTC'] = since_at.utc.iso8601
        params['RelativeTakeDirection'] = 'TakeAfter'
      end
    when 'created'
      params['ChatOrderBy'] = 'CreatedAtUTC'
      params['Order'] = 'Asc'
      params['DateStartCreatedAtUTC'] = since_at.utc.iso8601 if since_at
      params['DateEndCreatedAtUTC'] = until_at.utc.iso8601 if until_at
    else
      raise ArgumentError, "Invalid filter_mode #{filter_mode.inspect}; allowed values: #{ALLOWED_FILTER_MODES.join(', ')}"
    end
    params
  end

  def discover_organization_id!
    data = get_json('members/me', {}, include_organization_id: false)
    organizations = data['organizations']
    raise Error, 'Umbler /members/me/ response did not contain organizations' unless organizations.is_a?(Array) && organizations.all?(Hash)

    ids = organizations.filter_map { |org| org['id'].to_s.strip.presence }.uniq
    raise Error, 'No Umbler organization found for token' if ids.empty?
    raise Error, "Multiple Umbler organizations available (#{ids.size}); set UMBLER_ORGANIZATION_ID explicitly" if ids.many?

    ids.first
  end

  def fetch_channels
    data = get_json('channels', {}, allow_array: true)
    extract_items_array(data, 'Umbler returned an invalid channels payload')
  end

  def fetch_label_catalog
    tags = {}
    offset = 0
    loop do
      page = get_page_with_meta('tags', { Behavior: 'CountAllAndGetSlice', Skip: offset, Take: TAGS_PAGE_SIZE })
      page[:items].each { |item| add_catalog_tag(tags, item) }
      offset += page[:items].size
      return tags if offset >= page[:total]
      raise Error, 'Umbler label catalog is incomplete' if page[:items].empty?
    end
  end

  def add_catalog_tag(tags, item)
    id = item['id']
    raise Error, 'Invalid label in Umbler catalog' unless id.is_a?(String) && id.present? && !tags.key?(id)

    tags[id] = item
  end

  def get_page_with_meta(resource, parameters)
    result = get_json(resource, parameters)
    items = result['items']
    page_info = result['page']
    total = page_info.is_a?(Hash) ? page_info['totalItems'] : nil
    raise Error, 'Umbler returned an invalid result page' unless valid_page_payload?(items, total)

    { items: items, total: total, max_take: extract_max_take(page_info) }
  end

  def valid_page_payload?(items, total)
    items.is_a?(Array) && items.all?(Hash) && total.is_a?(Integer) && total >= items.size
  end

  def extract_max_take(page_info)
    max_take = page_info['maxTake']
    max_take if max_take.is_a?(Integer) && max_take.positive?
  end

  def extract_items_array(data, error_message)
    items = if data.is_a?(Array)
              data
            elsif data['messages'].is_a?(Array)
              data['messages']
            else
              data['items']
            end
    raise Error, error_message unless items.is_a?(Array) && items.all?(Hash)

    items
  end

  def get_json(resource, parameters, include_organization_id: true, allow_array: false)
    query = include_organization_id ? { 'organizationId' => organization_id }.merge(parameters.stringify_keys) : parameters
    response = @transport.get(build_uri(resource, query))
    parse_json_response(response, allow_array: allow_array)
  end

  def build_uri(resource, query)
    uri = URI("#{BASE_URL}/#{resource}/")
    uri.query = URI.encode_www_form(query) if query.present?
    uri
  end

  def parse_json_response(response, allow_array:)
    data = JSON.parse(response.body)
    valid = data.is_a?(Hash) || (allow_array && data.is_a?(Array))
    raise Error, 'Umbler returned an invalid response' unless valid

    data
  rescue JSON::ParserError, TypeError
    raise Error, 'Umbler returned invalid JSON', cause: nil
  end

  def validate_segment!(value, name)
    text = value.to_s.strip
    raise ArgumentError, "Invalid #{name}" unless text.match?(SAFE_PATH_SEGMENT) && text.exclude?('..')

    text
  end

  def encode_segment!(value, name)
    URI.encode_uri_component(validate_segment!(value, name))
  end
end
