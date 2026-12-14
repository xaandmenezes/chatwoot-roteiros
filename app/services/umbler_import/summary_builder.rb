require 'time'

class UmblerImport::SummaryBuilder
  def self.compute_timestamps(selection)
    msg_times = extract_message_times(selection.messages)
    first_msg = msg_times.min
    chat_created = earliest_chat_timestamp(selection.chat, first_msg)
    last_activity = msg_times.max || parse_time(selection.chat.dig('lastMessage', 'eventAtUTC')) || chat_created

    {
      contact_created_at: parse_time(selection.chat.dig('contact', 'createdAtUTC')) || chat_created,
      chat_created_at: chat_created,
      first_message_at: first_msg,
      last_activity_at: last_activity,
      first_reply_at: first_public_outgoing_time(selection.messages)
    }
  end

  def self.build(context:, outcome: nil, existing_source_ids: Set.new)
    mapped = context.fetch(:mapped_messages)
    deduped = outcome ? outcome.deduped_count : mapped.count { |entry| existing_source_ids.include?(entry.source_id) }
    imported = outcome ? outcome.imported_count : 0

    UmblerImport::SingleChatImporter::Result.new(
      **core_fields(context, outcome),
      **message_fields(mapped, imported, deduped),
      **media_fields(mapped),
      **label_fields(context.fetch(:label_resolution))
    )
  end

  def self.format_import_lines(result, account:, inbox:)
    mode = result.dry_run ? 'DRY RUN' : 'APPLIED'
    [
      "[#{mode}] Umbler pilot import summary:",
      "  batch_id=#{result.batch_id} account_id=#{account.id} inbox_id=#{inbox.id} (#{inbox.name})",
      format_source_line(result),
      format_contact_line(result),
      format_dates_line(result),
      format_counts_line(result),
      format_media_line(result),
      "  labels: contact=#{result.contact_labels} conversation=#{result.conversation_labels} skipped=#{result.skipped_labels}"
    ]
  end

  def self.format_rollback_lines(result)
    mode = result.dry_run ? 'DRY RUN' : 'APPLIED'
    [
      "[#{mode}] Umbler pilot rollback summary:",
      "  account_id=#{result.account_id} batch_id=#{result.batch_id}",
      "  messages_deleted=#{result.messages_deleted} attachments_deleted=#{result.attachments_deleted} blobs_purged=#{result.blobs_purged}",
      "  conversations_deleted=#{result.conversations_deleted} " \
      "conversations_preserved=#{result.conversations_preserved_with_other_messages}",
      "  contact_inboxes_deleted=#{result.contact_inboxes_deleted} contacts_deleted=#{result.contacts_deleted} " \
      "contacts_preserved=#{result.contacts_preserved_with_other_conversations}"
    ]
  end

  class << self
    private

    def format_source_line(result)
      "  umbler_org=#{result.organization_id} channel=#{result.channel_name || result.channel_id || 'n/a'} " \
        "umbler_chat_id=#{result.umbler_chat_id} selection_mode=#{result.selection_mode}"
    end

    def format_contact_line(result)
      "  contact_phone=#{result.masked_phone} name_present=#{result.contact_name_present} " \
        "contact_id=#{result.contact_id || 'dry-run'} conversation_display_id=#{result.conversation_display_id || 'dry-run'} " \
        "conversation_status=#{result.conversation_status}"
    end

    def format_dates_line(result)
      "  dates: chat_created_at=#{result.chat_created_at&.iso8601} first_message_at=#{result.first_message_at&.iso8601} " \
        "last_message_at=#{result.last_message_at&.iso8601}"
    end

    def format_counts_line(result)
      "  messages: total=#{result.messages_total} imported=#{result.messages_imported} deduped=#{result.messages_deduped} " \
        "by_direction=#{result.messages_by_direction} by_type=#{result.messages_by_type}"
    end

    def format_media_line(result)
      "  media: total=#{result.media_total} downloaded=#{result.media_downloaded} fallback=#{result.media_fallback} " \
        "exceeds_limit=#{result.media_exceeds_limit} failed_source=#{result.media_failed_source}"
    end

    def core_fields(context, outcome)
      selection = context.fetch(:selection)
      timestamps = context.fetch(:timestamps)
      channel = selection.channel.is_a?(Hash) ? selection.channel : {}
      {
        dry_run: context.fetch(:dry_run), batch_id: context.fetch(:batch_id), organization_id: context.fetch(:organization_id),
        channel_id: channel['id'], channel_name: channel['name'], umbler_chat_id: selection.chat.fetch('id'),
        selection_mode: selection.selection_mode, masked_phone: UmblerImport::PhoneMatcher.mask(selection.phone_number),
        contact_name_present: selection.chat.dig('contact', 'name').to_s.strip.present?,
        **record_id_fields(context, outcome), **timestamp_fields(timestamps)
      }
    end

    def record_id_fields(context, outcome)
      unless outcome
        return {
          contact_id: nil, contact_inbox_id: nil, conversation_id: nil,
          conversation_display_id: nil, conversation_status: context.fetch(:conversation_status)
        }
      end

      {
        contact_id: outcome.contact.id,
        contact_inbox_id: outcome.contact_inbox.id,
        conversation_id: outcome.conversation.id,
        conversation_display_id: outcome.conversation.display_id,
        conversation_status: outcome.conversation.status
      }
    end

    def timestamp_fields(timestamps)
      {
        chat_created_at: timestamps[:chat_created_at],
        first_message_at: timestamps[:first_message_at],
        last_message_at: timestamps[:last_activity_at]
      }
    end

    def message_fields(mapped_messages, imported, deduped)
      {
        messages_total: mapped_messages.size,
        messages_imported: imported,
        messages_deduped: deduped,
        messages_by_type: mapped_messages.group_by(&:message_type_name).transform_values(&:size),
        messages_by_direction: mapped_messages.group_by(&:direction).transform_values(&:size)
      }
    end

    def media_fields(mapped_messages)
      results = mapped_messages.filter_map(&:media_result)
      {
        media_total: results.size,
        media_downloaded: results.count(&:downloaded?),
        media_fallback: results.count(&:fallback?),
        media_exceeds_limit: results.count { |item| item.reason == :exceeds_size_limit },
        media_failed_source: results.count { |item| item.reason == :source_download_failed }
      }
    end

    def label_fields(resolution)
      {
        contact_labels: resolution.contact_labels.pluck(:title),
        conversation_labels: resolution.conversation_labels.pluck(:title),
        skipped_labels: resolution.skipped_labels
      }
    end

    def extract_message_times(messages)
      messages.filter_map { |msg| parse_time(msg['eventAtUTC']) || parse_time(msg['createdAtUTC']) }
    end

    def earliest_chat_timestamp(chat, first_msg)
      chat_created = parse_time(chat['createdAtUTC']) || first_msg || Time.current.utc
      return first_msg if first_msg && first_msg < chat_created

      chat_created
    end

    def first_public_outgoing_time(messages)
      first_reply = messages.find { |msg| msg['isPrivate'] != true && msg['source'].to_s != 'Contact' }
      return unless first_reply

      parse_time(first_reply['eventAtUTC']) || parse_time(first_reply['createdAtUTC'])
    end

    def parse_time(value)
      return value.utc if value.is_a?(Time)
      return if value.blank?

      Time.iso8601(value.to_s).utc
    rescue ArgumentError
      nil
    end
  end
end
