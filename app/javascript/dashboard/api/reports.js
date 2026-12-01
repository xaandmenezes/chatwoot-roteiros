/* global axios */
import ApiClient from './ApiClient';

const getTimeOffset = () => -new Date().getTimezoneOffset() / 60;

class ReportsAPI extends ApiClient {
  constructor() {
    super('reports', { accountScoped: true, apiVersion: 'v2' });
  }

  getReports({
    metric,
    from,
    to,
    type = 'account',
    id,
    groupBy,
    businessHours,
  }) {
    return axios.get(`${this.url}`, {
      params: {
        metric,
        since: from,
        until: to,
        type,
        id,
        group_by: groupBy,
        business_hours: businessHours,
        timezone_offset: getTimeOffset(),
      },
    });
  }

  getDrilldown({
    metric,
    bucketTimestamp,
    from,
    to,
    type = 'account',
    id,
    groupBy,
    businessHours,
    page,
    perPage,
    signal,
  }) {
    const requestConfig = {
      params: {
        metric,
        bucket_timestamp: bucketTimestamp,
        since: from,
        until: to,
        type,
        id,
        group_by: groupBy,
        business_hours: businessHours,
        timezone_offset: getTimeOffset(),
        page,
        per_page: perPage,
      },
    };

    if (signal) {
      requestConfig.signal = signal;
    }

    return axios.get(`${this.url}/drilldown`, requestConfig);
  }

  // eslint-disable-next-line default-param-last
  getSummary(since, until, type = 'account', id, groupBy, businessHours) {
    return axios.get(`${this.url}/summary`, {
      params: {
        since,
        until,
        type,
        id,
        group_by: groupBy,
        business_hours: businessHours,
        timezone_offset: getTimeOffset(),
      },
    });
  }

  getConversationMetric(type = 'account', page = 1) {
    return axios.get(`${this.url}/conversations`, {
      params: {
        type,
        page,
      },
    });
  }

  getAgentReports({ from: since, to: until, businessHours }) {
    return axios.get(`${this.url}/agents`, {
      params: { since, until, business_hours: businessHours },
    });
  }

  getConversationsSummaryReports({ from: since, to: until, businessHours }) {
    return axios.get(`${this.url}/conversations_summary`, {
      params: { since, until, business_hours: businessHours },
    });
  }

  getConversationTrafficCSV({ daysBefore = 6 } = {}) {
    return axios.get(`${this.url}/conversation_traffic`, {
      params: { timezone_offset: getTimeOffset(), days_before: daysBefore },
    });
  }

  getLabelReports({ from: since, to: until, businessHours }) {
    return axios.get(`${this.url}/labels`, {
      params: { since, until, business_hours: businessHours },
    });
  }

  getInboxReports({ from: since, to: until, businessHours }) {
    return axios.get(`${this.url}/inboxes`, {
      params: { since, until, business_hours: businessHours },
    });
  }

  getTeamReports({ from: since, to: until, businessHours }) {
    return axios.get(`${this.url}/teams`, {
      params: { since, until, business_hours: businessHours },
    });
  }

  getBotMetrics({ from, to } = {}) {
    return axios.get(`${this.url}/bot_metrics`, {
      params: { since: from, until: to },
    });
  }

  getBotSummary({ from, to, groupBy, businessHours } = {}) {
    return axios.get(`${this.url}/bot_summary`, {
      params: {
        since: from,
        until: to,
        type: 'account',
        group_by: groupBy,
        business_hours: businessHours,
      },
    });
  }

  getAttributionReport({
    from,
    to,
    groupBy,
    dateMode,
    view,
    attributionScope,
    originChannel,
    inboxIds,
    assigneeId,
    label,
    sortBy,
    sortOrder,
    page,
    perPage,
    signal,
  } = {}) {
    const requestConfig = {
      params: {
        since: from,
        until: to,
        group_by: groupBy,
        date_mode: dateMode,
        view,
        attribution_scope: attributionScope,
        origin_channel: originChannel,
        inbox_ids: inboxIds,
        assignee_id: assigneeId,
        label,
        sort_by: sortBy,
        sort_order: sortOrder,
        page,
        per_page: perPage,
        timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
        timezone_offset: getTimeOffset(),
      },
    };

    if (signal) {
      requestConfig.signal = signal;
    }

    return axios.get(`${this.url}/attribution`, requestConfig);
  }

  downloadAttributionReport({
    from,
    to,
    dateMode,
    view,
    attributionScope,
    originChannel,
    inboxIds,
    assigneeId,
    label,
    sortBy,
    sortOrder,
    signal,
  } = {}) {
    const requestConfig = {
      params: {
        since: from,
        until: to,
        date_mode: dateMode,
        view,
        attribution_scope: attributionScope,
        origin_channel: originChannel,
        inbox_ids: inboxIds,
        assignee_id: assigneeId,
        label,
        sort_by: sortBy,
        sort_order: sortOrder,
        timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
        timezone_offset: getTimeOffset(),
      },
    };

    if (signal) {
      requestConfig.signal = signal;
    }

    return axios.get(`${this.url}/attribution_export`, requestConfig);
  }

  getAttributionDrilldown({
    from,
    to,
    dateMode,
    view,
    stageRole,
    attributionScope,
    originChannel,
    inboxIds,
    assigneeId,
    label,
    origin_label: originLabel,
    origin_type: originType,
    campaign_label: campaignLabel,
    content_label: contentLabel,
    first_touch_label: firstTouchLabel,
    bridge_label: bridgeLabel,
    passeio,
    travel_month: travelMonth,
    page,
    perPage,
    signal,
  } = {}) {
    const requestConfig = {
      params: {
        since: from,
        until: to,
        date_mode: dateMode,
        view,
        stage_role: stageRole,
        attribution_scope: attributionScope,
        origin_channel: originChannel,
        inbox_ids: inboxIds,
        assignee_id: assigneeId,
        label,
        origin_label: originLabel,
        origin_type: originType,
        campaign_label: campaignLabel,
        content_label: contentLabel,
        first_touch_label: firstTouchLabel,
        bridge_label: bridgeLabel,
        passeio,
        travel_month: travelMonth,
        page,
        per_page: perPage,
        timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
        timezone_offset: getTimeOffset(),
      },
    };

    if (signal) {
      requestConfig.signal = signal;
    }

    return axios.get(`${this.url}/attribution_drilldown`, requestConfig);
  }

  getTrackingAuditReport({ from, to, inboxIds, sampleLimit, signal } = {}) {
    const requestConfig = {
      params: {
        since: from,
        until: to,
        inbox_ids: inboxIds,
        sample_limit: sampleLimit,
        timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
        timezone_offset: getTimeOffset(),
      },
    };

    if (signal) {
      requestConfig.signal = signal;
    }

    return axios.get(`${this.url}/tracking_audit`, requestConfig);
  }
}

export default new ReportsAPI();
