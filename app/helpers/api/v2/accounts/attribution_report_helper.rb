module Api::V2::Accounts::AttributionReportHelper
  def attribution
    render json: attribution_builder.build
  rescue ArgumentError
    head :unprocessable_entity
  end

  def attribution_export
    csv_data = attribution_builder.csv_export
    response.headers['Content-Disposition'] = 'attachment; filename=attribution_report.csv'
    render plain: csv_data, content_type: 'text/csv'
  rescue ArgumentError
    head :unprocessable_entity
  end

  def attribution_drilldown
    render json: attribution_drilldown_builder.build
  rescue ArgumentError
    head :unprocessable_entity
  end

  def tracking_audit
    render json: tracking_audit_builder.build
  rescue ArgumentError
    head :unprocessable_entity
  end

  private

  def attribution_builder
    V2::Reports::AttributionReportBuilder.new(
      account: Current.account,
      user: Current.user,
      params: attribution_params
    )
  end

  def attribution_drilldown_builder
    V2::Reports::AttributionDrilldownBuilder.new(
      account: Current.account,
      user: Current.user,
      params: attribution_drilldown_params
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
      :since, :until, :group_by, :date_mode, :view, :attribution_scope, :origin_channel,
      :assignee_id, :label, :sort_by, :sort_order, :page, :per_page,
      :timezone, :timezone_offset, inbox_ids: []
    ).to_h.symbolize_keys
    permitted[:inbox_ids] ||= params[:inbox_ids] if params[:inbox_ids].is_a?(String)
    permitted
  end

  def attribution_drilldown_params
    permitted = params.permit(
      :since, :until, :date_mode, :view, :stage_role, :attribution_scope, :origin_channel,
      :assignee_id, :label, :page, :per_page, :timezone, :timezone_offset,
      :origin_label, :origin_type, :campaign_label, :content_label,
      :first_touch_label, :bridge_label, :passeio, :travel_month,
      inbox_ids: []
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
