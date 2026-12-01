module Api::V2::Accounts::AttributionReportHelper
  private

  def attribution_builder
    V2::Reports::AttributionReportBuilder.new(
      account: Current.account,
      user: Current.user,
      params: attribution_params
    )
  end

  def tracking_audit_builder
    V2::Reports::TrackingAuditBuilder.new(
      account: Current.account,
      user: Current.user,
      params: tracking_audit_params
    )
  end

  def attribution_params
    permitted = params.permit(
      :since, :until, :group_by, :date_mode, :attribution_scope, :origin_channel,
      :assignee_id, :label, :sort_by, :sort_order, :page, :per_page,
      :timezone, :timezone_offset, inbox_ids: []
    ).to_h.symbolize_keys
    permitted[:inbox_ids] ||= params[:inbox_ids] if params[:inbox_ids].is_a?(String)
    permitted
  end

  def tracking_audit_params
    permitted = params.permit(
      :since, :until, :sample_limit, :timezone, :timezone_offset, inbox_ids: []
    ).to_h.symbolize_keys
    permitted[:inbox_ids] ||= params[:inbox_ids] if params[:inbox_ids].is_a?(String)
    permitted
  end
end
