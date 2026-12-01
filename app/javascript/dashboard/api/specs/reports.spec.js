import reportsAPI from '../reports';
import ApiClient from '../ApiClient';

const timezoneOffset = () => -new Date().getTimezoneOffset() / 60;

describe('#Reports API', () => {
  it('creates correct instance', () => {
    expect(reportsAPI).toBeInstanceOf(ApiClient);
    expect(reportsAPI.apiVersion).toBe('/api/v2');
    expect(reportsAPI).toHaveProperty('get');
    expect(reportsAPI).toHaveProperty('show');
    expect(reportsAPI).toHaveProperty('create');
    expect(reportsAPI).toHaveProperty('update');
    expect(reportsAPI).toHaveProperty('delete');
    expect(reportsAPI).toHaveProperty('getReports');
    expect(reportsAPI).toHaveProperty('getDrilldown');
    expect(reportsAPI).toHaveProperty('getSummary');
    expect(reportsAPI).toHaveProperty('getAgentReports');
    expect(reportsAPI).toHaveProperty('getLabelReports');
    expect(reportsAPI).toHaveProperty('getInboxReports');
    expect(reportsAPI).toHaveProperty('getTeamReports');
    expect(reportsAPI).toHaveProperty('getAttributionReport');
    expect(reportsAPI).toHaveProperty('downloadAttributionReport');
  });
  describe('API calls', () => {
    const originalAxios = window.axios;
    const axiosMock = {
      post: vi.fn(() => Promise.resolve()),
      get: vi.fn(() => Promise.resolve()),
      patch: vi.fn(() => Promise.resolve()),
      delete: vi.fn(() => Promise.resolve()),
    };

    beforeEach(() => {
      window.axios = axiosMock;
    });

    afterEach(() => {
      window.axios = originalAxios;
    });

    it('#getAccountReports', () => {
      reportsAPI.getReports({
        metric: 'conversations_count',
        from: 1621103400,
        to: 1621621800,
      });
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports', {
        params: {
          business_hours: undefined,
          group_by: undefined,
          id: undefined,
          metric: 'conversations_count',
          since: 1621103400,
          until: 1621621800,
          type: 'account',
          timezone_offset: timezoneOffset(),
        },
      });
    });

    it('#getAccountSummary', () => {
      reportsAPI.getSummary(1621103400, 1621621800);
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/summary', {
        params: {
          business_hours: undefined,
          group_by: undefined,
          id: undefined,
          since: 1621103400,
          timezone_offset: timezoneOffset(),
          type: 'account',
          until: 1621621800,
        },
      });
    });

    it('#getDrilldown', () => {
      reportsAPI.getDrilldown({
        metric: 'incoming_messages_count',
        bucketTimestamp: 1621103400,
        from: 1621103400,
        to: 1621621800,
        type: 'inbox',
        id: 1,
        groupBy: 'day',
        businessHours: false,
        page: 2,
        perPage: 25,
      });
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/drilldown', {
        params: {
          metric: 'incoming_messages_count',
          bucket_timestamp: 1621103400,
          since: 1621103400,
          until: 1621621800,
          type: 'inbox',
          id: 1,
          group_by: 'day',
          business_hours: false,
          timezone_offset: timezoneOffset(),
          page: 2,
          per_page: 25,
        },
      });
    });

    it('#getDrilldown with abort signal', () => {
      const controller = new AbortController();

      reportsAPI.getDrilldown({
        metric: 'incoming_messages_count',
        bucketTimestamp: 1621103400,
        signal: controller.signal,
      });

      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/drilldown', {
        params: {
          metric: 'incoming_messages_count',
          bucket_timestamp: 1621103400,
          since: undefined,
          until: undefined,
          type: 'account',
          id: undefined,
          group_by: undefined,
          business_hours: undefined,
          timezone_offset: timezoneOffset(),
          page: undefined,
          per_page: undefined,
        },
        signal: controller.signal,
      });
    });

    it('#getAgentReports', () => {
      reportsAPI.getAgentReports({
        from: 1621103400,
        to: 1621621800,
        businessHours: true,
      });
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/agents', {
        params: {
          since: 1621103400,
          until: 1621621800,
          business_hours: true,
        },
      });
    });

    it('#getLabelReports', () => {
      reportsAPI.getLabelReports({ from: 1621103400, to: 1621621800 });
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/labels', {
        params: {
          since: 1621103400,
          until: 1621621800,
        },
      });
    });

    it('#getInboxReports', () => {
      reportsAPI.getInboxReports({ from: 1621103400, to: 1621621800 });
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/inboxes', {
        params: {
          since: 1621103400,
          until: 1621621800,
        },
      });
    });

    it('#getTeamReports', () => {
      reportsAPI.getTeamReports({ from: 1621103400, to: 1621621800 });
      expect(axiosMock.get).toHaveBeenCalledWith('/api/v2/reports/teams', {
        params: {
          since: 1621103400,
          until: 1621621800,
        },
      });
    });

    it('#getBotMetrics', () => {
      reportsAPI.getBotMetrics({ from: 1621103400, to: 1621621800 });
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/bot_metrics',
        {
          params: {
            since: 1621103400,
            until: 1621621800,
          },
        }
      );
    });

    it('#getBotSummary', () => {
      reportsAPI.getBotSummary({
        from: 1621103400,
        to: 1621621800,
        groupBy: 'date',
        businessHours: true,
      });
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/bot_summary',
        {
          params: {
            since: 1621103400,
            until: 1621621800,
            type: 'account',
            group_by: 'date',
            business_hours: true,
          },
        }
      );
    });

    it('#getConversationMetric', () => {
      reportsAPI.getConversationMetric('account');
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/conversations',
        {
          params: {
            type: 'account',
            page: 1,
          },
        }
      );
    });

    it('#getAttributionReport', () => {
      const controller = new AbortController();

      reportsAPI.getAttributionReport({
        from: 1700000000,
        to: 1700604800,
        groupBy: 'day',
        dateMode: 'closed_at',
        view: 'origin',
        attributionScope: 'first_touch',
        originChannel: 'meta_ads',
        inboxIds: [1, 2],
        assigneeId: 7,
        label: 'vip',
        sortBy: 'conversations_count',
        sortOrder: 'desc',
        page: 2,
        perPage: 25,
        signal: controller.signal,
      });

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/attribution',
        {
          params: {
            since: 1700000000,
            until: 1700604800,
            group_by: 'day',
            date_mode: 'closed_at',
            view: 'origin',
            attribution_scope: 'first_touch',
            origin_channel: 'meta_ads',
            inbox_ids: [1, 2],
            assignee_id: 7,
            label: 'vip',
            sort_by: 'conversations_count',
            sort_order: 'desc',
            page: 2,
            per_page: 25,
            timezone: expect.any(String),
            timezone_offset: timezoneOffset(),
          },
          signal: controller.signal,
        }
      );
    });

    it('#downloadAttributionReport', () => {
      reportsAPI.downloadAttributionReport({
        from: 1700000000,
        to: 1700604800,
        dateMode: 'cohort',
        view: 'passeio',
        attributionScope: 'session',
        originChannel: 'tracked_link',
        inboxIds: [3],
        assigneeId: 9,
        label: 'promo',
        sortBy: 'campaign',
        sortOrder: 'asc',
      });

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/attribution_export',
        {
          params: {
            since: 1700000000,
            until: 1700604800,
            date_mode: 'cohort',
            view: 'passeio',
            attribution_scope: 'session',
            origin_channel: 'tracked_link',
            inbox_ids: [3],
            assignee_id: 9,
            label: 'promo',
            sort_by: 'campaign',
            sort_order: 'asc',
            timezone: expect.any(String),
            timezone_offset: timezoneOffset(),
          },
        }
      );
    });

    it('#getAttributionDrilldown', () => {
      const controller = new AbortController();

      reportsAPI.getAttributionDrilldown({
        from: 1700000000,
        to: 1700604800,
        dateMode: 'cohort',
        view: 'origin',
        stageRole: 'converted',
        origin_label: 'Meta Ads',
        origin_type: 'ad',
        page: 1,
        perPage: 25,
        signal: controller.signal,
      });

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/attribution_drilldown',
        {
          params: {
            since: 1700000000,
            until: 1700604800,
            date_mode: 'cohort',
            view: 'origin',
            stage_role: 'converted',
            attribution_scope: undefined,
            origin_channel: undefined,
            inbox_ids: undefined,
            assignee_id: undefined,
            label: undefined,
            origin_label: 'Meta Ads',
            origin_type: 'ad',
            campaign_label: undefined,
            content_label: undefined,
            first_touch_label: undefined,
            bridge_label: undefined,
            passeio: undefined,
            travel_month: undefined,
            page: 1,
            per_page: 25,
            timezone: expect.any(String),
            timezone_offset: timezoneOffset(),
          },
          signal: controller.signal,
        }
      );
    });

    it('#getTrackingAuditReport', () => {
      const controller = new AbortController();

      reportsAPI.getTrackingAuditReport({
        from: 1700000000,
        to: 1700604800,
        inboxIds: [1],
        sampleLimit: 25,
        signal: controller.signal,
      });

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v2/reports/tracking_audit',
        {
          params: {
            since: 1700000000,
            until: 1700604800,
            inbox_ids: [1],
            sample_limit: 25,
            timezone: expect.any(String),
            timezone_offset: timezoneOffset(),
          },
          signal: controller.signal,
        }
      );
    });
  });
});
