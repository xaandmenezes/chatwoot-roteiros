require 'securerandom'

class UmblerImport::SingleChatImporter
  ALLOWED_OPTIONS = %i[
    token organization_id chat_id phone channel_name channel_id
    require_new_contact dry_run batch_id max_media_bytes conversation_status
  ].freeze

  Result = Struct.new(
    :dry_run, :batch_id, :organization_id, :channel_id, :channel_name, :umbler_chat_id,
    :selection_mode, :masked_phone, :contact_name_present,
    :contact_id, :contact_inbox_id, :conversation_id, :conversation_display_id, :conversation_status,
    :chat_created_at, :first_message_at, :last_message_at,
    :messages_total, :messages_imported, :messages_deduped, :messages_by_type, :messages_by_direction,
    :media_total, :media_downloaded, :media_fallback, :media_exceeds_limit, :media_failed_source,
    :contact_labels, :conversation_labels, :skipped_labels,
    keyword_init: true
  )

  def initialize(account:, inbox:, client: nil, **options)
    unknown_keys = options.keys - ALLOWED_OPTIONS
    raise ArgumentError, "Unknown options: #{unknown_keys.join(', ')}" if unknown_keys.any?

    @account = account
    @inbox = inbox
    @options = options
    @token = options[:token].to_s.strip.presence
    @conversation_status = UmblerImport::RecordWriter.normalize_conversation_status!(options[:conversation_status])
    @client = client || UmblerImport::Client.new(token: @token, organization_id: options[:organization_id])
    @require_new_contact = options.fetch(:require_new_contact, true)
    @dry_run = options.fetch(:dry_run, true)
    @batch_id = options[:batch_id].to_s.strip.presence || generate_batch_id
    @max_media_bytes = options.fetch(:max_media_bytes, UmblerImport::MediaDownloader::DEFAULT_MAX_MEDIA_BYTES)
  end

  def perform
    validate_configuration!
    selection = select_chat
    label_applier = build_label_applier(selection.chat)
    label_resolution = label_applier.resolve(selection.chat)
    existing_source_ids = existing_conversation_source_ids(selection.chat.fetch('id'))
    timestamps = UmblerImport::SummaryBuilder.compute_timestamps(selection)
    mapped_messages, uploaded_blobs = prepare_messages(selection, timestamps[:chat_created_at], existing_source_ids)

    context = summary_context(selection, mapped_messages, label_resolution, timestamps)
    return UmblerImport::SummaryBuilder.build(context: context, existing_source_ids: existing_source_ids) if @dry_run

    write_and_summarize(context: context, label_applier: label_applier, uploaded_blobs: uploaded_blobs)
  end

  private

  def validate_configuration!
    raise ArgumentError, 'account is required' unless @account.is_a?(Account)
    raise ArgumentError, 'inbox is required' unless @inbox.is_a?(Inbox)
    raise ArgumentError, 'inbox does not belong to account' unless @inbox.account_id == @account.id
    raise ArgumentError, 'Umbler single-chat pilot only supports Channel::Api inboxes' unless @inbox.api?
    raise ArgumentError, 'max_media_bytes must be positive' unless @max_media_bytes.is_a?(Integer) && @max_media_bytes.positive?
  end

  def select_chat
    UmblerImport::ChatSelector.new(
      account: @account, inbox: @inbox, client: @client, require_new_contact: @require_new_contact
    ).select(
      chat_id: @options[:chat_id].to_s.strip.presence,
      phone: @options[:phone].to_s.strip.presence,
      channel_name: @options[:channel_name].to_s.strip.presence,
      channel_id: @options[:channel_id].to_s.strip.presence
    )
  end

  def build_label_applier(chat)
    tags_present = Array(chat['tags']).any? || Array(chat.dig('contact', 'tags')).any?
    catalog = tags_present ? @client.label_catalog : {}
    UmblerImport::LabelApplier.new(account: @account, catalog: catalog)
  end

  def existing_conversation_source_ids(umbler_chat_id)
    conversation = @account.conversations.find_by(inbox_id: @inbox.id, identifier: "umbler:#{umbler_chat_id}")
    return Set.new unless conversation

    conversation.messages.where.not(source_id: nil).pluck(:source_id).to_set
  end

  def prepare_messages(selection, fallback_time, existing_source_ids)
    downloader = UmblerImport::MediaDownloader.new(token: @token, max_media_bytes: @max_media_bytes, dry_run: @dry_run)
    mapper = UmblerImport::MessageMapper.new(account: @account, inbox: @inbox, batch_id: @batch_id, fallback_time: fallback_time)
    uploaded_blobs = []
    mapped = selection.messages.map do |raw_message|
      source_id = "umbler:#{raw_message['id'].to_s.strip}"
      media_result = existing_source_ids.include?(source_id) ? nil : downloader.fetch(raw_message)
      uploaded_blobs << media_result.blob if media_result&.downloaded?
      mapper.map(raw_message, media_result: media_result)
    end
    [mapped, uploaded_blobs]
  rescue StandardError
    purge_unattached_blobs(uploaded_blobs)
    raise
  end

  def write_and_summarize(context:, label_applier:, uploaded_blobs:)
    writer = UmblerImport::RecordWriter.new(
      account: @account, inbox: @inbox, batch_id: @batch_id,
      require_new_contact: @require_new_contact, conversation_status: @conversation_status
    )
    outcome = writer.write!(
      selection: context[:selection], mapped_messages: context[:mapped_messages],
      label_applier: label_applier, label_resolution: context[:label_resolution], timestamps: context[:timestamps]
    )
    UmblerImport::SummaryBuilder.build(context: context, outcome: outcome)
  ensure
    purge_unattached_blobs(uploaded_blobs)
  end

  def summary_context(selection, mapped_messages, label_resolution, timestamps)
    {
      dry_run: @dry_run,
      batch_id: @batch_id,
      organization_id: @client.organization_id,
      conversation_status: @conversation_status,
      selection: selection,
      mapped_messages: mapped_messages,
      label_resolution: label_resolution,
      timestamps: timestamps
    }
  end

  def purge_unattached_blobs(blobs)
    Array(blobs).each do |blob|
      next if blob.nil? || ActiveStorage::Attachment.exists?(blob_id: blob.id)

      blob.purge
    rescue StandardError => e
      Rails.logger.warn("Umbler import could not purge orphan blob #{blob.id}: #{e.class}")
    end
  end

  def generate_batch_id
    "umbler-pilot-#{Time.current.utc.strftime('%Y%m%dT%H%M%SZ')}-#{SecureRandom.hex(4)}"
  end
end
