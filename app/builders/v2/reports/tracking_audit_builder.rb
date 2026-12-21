class V2::Reports::TrackingAuditBuilder
  include TimezoneHelper
  include V2::Reports::Attribution::FieldNodes

  DEFAULT_SAMPLE_LIMIT = 25
  MAX_SAMPLE_LIMIT = 100
  LAYER_ORDER = [
    ['ref_code', 99],
    ['ad_payload', 95],
    ['attribution_rule', 85],
    ['temporal_window', 65],
    ['tag_map', 55],
    ['unknown', 0]
  ].freeze

  def initialize(account:, user:, params:)
    @account = account
    @user = user
    @params = (params || {}).to_h.symbolize_keys
    @query = V2::Reports::Attribution::Params.new(@params, timezone: timezone)
    @sample_limit = parse_sample_limit(@params[:sample_limit])
  end

  def build
    layer_counts = compute_layer_counts
    alignment = alignment_result
    lid = lid_result
    quality = quality_result(layer_counts)

    {
      summary: build_summary(layer_counts, alignment[:matrix][:totals], lid[:count]),
      quality: quality[:metrics],
      layers: build_layers(layer_counts),
      alignment_matrix: alignment[:matrix],
      samples: {
        divergent: alignment[:divergent_samples],
        unknown: unknown_samples,
        unresolved_lid: lid[:samples],
        conflicts: quality[:conflict_samples],
        unverified_ref: quality[:unverified_ref_samples]
      }
    }
  end

  private

  attr_reader :account, :user, :params, :query, :sample_limit

  def timezone
    @timezone ||= timezone_name_from_params(params[:timezone], params[:timezone_offset]) || 'UTC'
  end

  def parse_sample_limit(raw)
    return DEFAULT_SAMPLE_LIMIT if raw.blank?

    parsed = Integer(raw.to_s.strip, 10)
    raise ArgumentError, 'Invalid sample_limit' if parsed <= 0

    [parsed, MAX_SAMPLE_LIMIT].min
  rescue ArgumentError, TypeError
    raise ArgumentError, 'Invalid sample_limit'
  end

  def scoped_conversations
    @scoped_conversations ||= begin
      scope = Conversations::PermissionFilterService.new(account.conversations, user, account).perform
      scope = exclude_whatsapp_groups(scope)
      scope = scope.left_outer_joins(:psr_conversation_attribution)
      scope = scope.where(inbox_id: query.inbox_ids) if query.inbox_ids.present?
      scope.where(conversations: { created_at: query.range })
    end
  end

  def exclude_whatsapp_groups(scope)
    whatsapp_jid = json_text_node(Conversation.arel_table, :additional_attributes, 'whatsapp_jid')
    scope.where.not(whatsapp_jid.not_eq(nil).and(whatsapp_jid.matches('%@g.us')))
  end

  def compute_layer_counts
    raw = scoped_conversations.group(Psr::ConversationAttribution.arel_table[:resolution_method]).count
    counts = LAYER_ORDER.to_h { |method, _conf| [method, 0] }

    raw.each do |method, count|
      key = counts.key?(method) ? method : 'unknown'
      counts[key] += count
    end
    counts
  end

  def click_candidates_count
    attr_table = Psr::ConversationAttribution.arel_table
    legacy_channel = json_text_node(Conversation.arel_table, :custom_attributes, 'session_origin_channel')
    legacy_ref = json_text_node(Conversation.arel_table, :custom_attributes, 'session_ref_code')

    predicate = attr_table[:resolution_method].in(%w[ref_code temporal_window])
                                              .or(attr_table[:origin_channel].eq('tracked_link'))
                                              .or(attr_table[:ref_code].not_eq(nil).and(attr_table[:ref_code].not_eq('')))
                                              .or(legacy_channel.eq('tracked_link'))
                                              .or(legacy_ref.not_eq(nil).and(legacy_ref.not_eq('')))

    scoped_conversations.where(predicate).count
  end

  def build_summary(layer_counts, alignment_totals, unresolved_lid_count)
    total = layer_counts.values.sum
    tracked = total - layer_counts['unknown']
    click_metrics = build_click_summary(layer_counts, tracked)

    {
      total_conversations: total,
      tracked_conversations: tracked,
      unknown_conversations: layer_counts['unknown'],
      tracking_coverage_rate: percentage(tracked, total),
      **click_metrics,
      compared_count: alignment_totals[:compared],
      aligned_count: alignment_totals[:aligned],
      divergent_count: alignment_totals[:divergent],
      alignment_rate: alignment_totals[:alignment_rate],
      unresolved_lid_count: unresolved_lid_count
    }
  end

  def build_click_summary(layer_counts, tracked)
    ref_code_count = layer_counts['ref_code']
    temporal_window_count = layer_counts['temporal_window']
    click_matched = ref_code_count + temporal_window_count
    click_candidates = click_candidates_count

    {
      ref_code_count: ref_code_count,
      temporal_window_count: temporal_window_count,
      click_matched_count: click_matched,
      click_candidates_count: click_candidates,
      click_match_rate: percentage(click_matched, tracked),
      ref_code_preservation_rate: percentage(ref_code_count, click_candidates)
    }
  end

  def build_layers(layer_counts)
    total = layer_counts.values.sum

    LAYER_ORDER.map do |method, confidence|
      count = layer_counts[method]
      {
        key: method,
        confidence: confidence,
        count: count,
        percentage: percentage(count, total)
      }
    end
  end

  def alignment_result
    @alignment_result ||= V2::Reports::TrackingAudit::AlignmentAnalyzer.new(
      account: account,
      scoped_conversations: scoped_conversations,
      sample_limit: sample_limit
    ).build
  end

  def lid_result
    @lid_result ||= V2::Reports::TrackingAudit::LidDetector.new(
      scoped_conversations: scoped_conversations,
      sample_limit: sample_limit
    ).build
  end

  def quality_result(layer_counts)
    V2::Reports::TrackingAudit::QualityAnalyzer.new(
      scoped_conversations: scoped_conversations,
      layer_counts: layer_counts,
      sample_limit: sample_limit
    ).build
  end

  def unknown_samples
    scoped_conversations
      .where(Psr::ConversationAttribution.arel_table[:id].eq(nil))
      .includes(:contact, :inbox, :assignee, :labels)
      .reorder(created_at: :desc, id: :desc)
      .limit(sample_limit)
      .map do |conversation|
        {
          id: conversation.id,
          display_id: conversation.display_id,
          contact_name: conversation.contact&.name,
          inbox_name: conversation.inbox&.name,
          assignee_name: conversation.assignee&.name,
          created_at: conversation.created_at.to_i,
          labels: conversation.labels.map(&:name)
        }
      end
  end

  def percentage(numerator, denominator)
    return 0.0 unless denominator.positive?

    ((numerator.to_f / denominator) * 100).round(2)
  end
end
