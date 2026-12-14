module Psr::Ai::SchemaFallback
  SCHEMA_ERROR_STATUSES = [400, 422].freeze
  SCHEMA_UNSUPPORTED_KEYWORDS = /\b(?:response_format|json_schema)\b/i
  SCHEMA_STATUS_MESSAGE_PATTERN = /\b(?:400|422)\b/
  JSON_ONLY_INSTRUCTION = 'Return ONLY a valid JSON object without markdown code fences or extra commentary.'.freeze

  module_function

  def retryable?(provider, options, error)
    options[:schema].present? && provider.provider_type == 'openai_compatible' && unsupported_error?(error)
  end

  def degraded_options(options)
    combined_system = [options[:system].presence, json_instruction(options[:schema])].compact.join("\n\n")
    options.except(:schema).merge(system: combined_system)
  end

  def unsupported_error?(error)
    message = error.message.to_s
    return true if SCHEMA_UNSUPPORTED_KEYWORDS.match?(message)
    return false unless message.match?(/\bschema\b/i)

    SCHEMA_ERROR_STATUSES.include?(error_status(error)) || SCHEMA_STATUS_MESSAGE_PATTERN.match?(message)
  end

  def error_status(error)
    status = error.try(:status) || response_status(error.try(:response))
    return status.to_i if status.present?

    400 if defined?(RubyLLM::BadRequestError) && error.is_a?(RubyLLM::BadRequestError)
  end

  def response_status(response)
    return response.status if response.respond_to?(:status) && response.status.present?
    return unless response.is_a?(Hash)

    response[:status] || response['status']
  end

  def json_instruction(schema)
    schema_hash = extract_json_schema(schema)
    properties = schema_hash&.dig('properties') || schema_hash&.dig('schema', 'properties')
    return JSON_ONLY_INSTRUCTION unless properties.is_a?(Hash) && properties.any?

    "#{JSON_ONLY_INSTRUCTION} Required keys: #{properties.keys.join(', ')}.\nJSON schema: #{schema_hash.to_json}"
  end

  def extract_json_schema(schema)
    raw = if schema.respond_to?(:to_json_schema)
            schema.to_json_schema
          elsif schema.is_a?(Class) && schema.method_defined?(:to_json_schema)
            schema.new.to_json_schema
          else
            schema
          end
    raw.deep_stringify_keys if raw.is_a?(Hash)
  rescue StandardError
    nil
  end
end
