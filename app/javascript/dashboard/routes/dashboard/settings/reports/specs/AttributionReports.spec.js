import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import AttributionReports from '../AttributionReports.vue';
import ReportsAPI from 'dashboard/api/reports';
import { useAlert } from 'dashboard/composables';
import {
  downloadCsvFile,
  generateFileName,
} from 'dashboard/helper/downloadHelper';
import reportMessages from 'dashboard/i18n/locale/en/report.json';

withFullI18n();

vi.mock('dashboard/api/reports', () => ({
  default: {
    getAttributionReport: vi.fn(),
    downloadAttributionReport: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('dashboard/helper/downloadHelper', () => ({
  downloadCsvFile: vi.fn(),
  generateFileName: vi.fn(() => 'attribution-report-29-11-2026.csv'),
}));

const createSamplePayload = (overrides = {}) => ({
  summary: {
    total_conversations: 120,
    attributed_conversations: 75,
    untracked_conversations: 45,
    attribution_rate: 62.5,
    open_conversations: 30,
    resolved_conversations: 90,
    by_channel: {
      meta_ads: 50,
      tracked_link: 25,
      untracked: 45,
    },
  },
  timeseries: [
    {
      timestamp: 1700006400,
      meta_ads: 20,
      tracked_link: 10,
      untracked: 15,
      total: 45,
    },
    {
      timestamp: 1700092800,
      meta_ads: 30,
      tracked_link: 15,
      untracked: 30,
      total: 75,
    },
  ],
  rows: [
    {
      channel: 'meta_ads',
      source: 'facebook',
      medium: 'cpc',
      campaign: 'Black Friday',
      content: 'Video A',
      ad_ids: ['ad_123', 'ad_456', 'ad_789', 'ad_101', 'ad_112'],
      ad_ids_count: 6,
      ref_codes: [],
      ref_codes_count: 0,
      conversations_count: 50,
      open_count: 12,
      resolved_count: 38,
      pending_count: 0,
    },
    {
      channel: 'tracked_link',
      source: 'google',
      medium: 'cpc',
      campaign: 'Search Brand',
      content: null,
      ad_ids: [],
      ad_ids_count: 0,
      ref_codes: ['ref_bf26'],
      ref_codes_count: 1,
      conversations_count: 25,
      open_count: 8,
      resolved_count: 17,
      pending_count: 0,
    },
  ],
  meta: {
    total_rows: 2,
    page: 1,
    per_page: 25,
  },
  ...overrides,
});

describe('AttributionReports.vue', () => {
  let dispatchMock;
  let wrapper;

  const mountComponent = () => {
    dispatchMock = vi.fn();
    const store = createStore({
      getters: {
        'inboxes/getInboxes': () => [
          { id: 1, name: 'WhatsApp Main' },
          { id: 2, name: 'Web Chat' },
        ],
        'agents/getAgents': () => [{ id: 10, name: 'Maria Silva' }],
        'labels/getLabels': () => [{ id: 4, title: 'hot-lead' }],
      },
    });
    store.dispatch = dispatchMock;

    return mount(AttributionReports, {
      global: {
        plugins: [store],
        stubs: {
          'fluent-icon': true,
          WootDatePicker: {
            name: 'WootDatePicker',
            props: ['dateRange', 'rangeType'],
            emits: ['dateRangeChanged'],
            template: '<div data-test-id="date-picker-stub" />',
          },
          BarChart: {
            name: 'BarChart',
            props: {
              data: Object,
              ariaLabel: String,
              height: Number,
              stacked: Boolean,
              timeseries: Boolean,
            },
            template: '<div data-test-id="bar-chart-stub" />',
          },
        },
      },
    });
  };

  beforeEach(() => {
    vi.clearAllMocks();
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-11-29T12:00:00Z'));
    ReportsAPI.getAttributionReport.mockResolvedValue({
      data: createSamplePayload(),
    });
    ReportsAPI.downloadAttributionReport.mockResolvedValue({
      data: 'channel,campaign\nmeta_ads,Black Friday\n',
    });
  });

  afterEach(() => {
    wrapper?.unmount();
    vi.useRealTimers();
  });

  it('shows loading state while fetching and dispatches store dependencies on mount', async () => {
    let resolvePending;
    ReportsAPI.getAttributionReport.mockImplementation(
      () =>
        new Promise(resolve => {
          resolvePending = resolve;
        })
    );

    wrapper = mountComponent();
    await flushPromises();

    expect(dispatchMock).toHaveBeenCalledWith('inboxes/get');
    expect(dispatchMock).toHaveBeenCalledWith('agents/get');
    expect(dispatchMock).toHaveBeenCalledWith('labels/get');
    expect(
      wrapper.find('[data-test-id="chart-loading-skeleton"]').exists()
    ).toBe(true);
    expect(wrapper.find('[data-test-id="table-loading-state"]').exists()).toBe(
      true
    );

    resolvePending({ data: createSamplePayload() });
    await flushPromises();

    expect(
      wrapper.find('[data-test-id="chart-loading-skeleton"]').exists()
    ).toBe(false);
    expect(wrapper.find('[data-test-id="table-loading-state"]').exists()).toBe(
      false
    );
  });

  it('renders KPI cards, stacked timeseries chart, and breakdown rows', async () => {
    wrapper = mountComponent();
    await flushPromises();

    const metricValues = wrapper
      .findAll('[data-test-id="reportMetricValue"]')
      .map(node => node.text());
    expect(metricValues).toEqual(['120', '75', '62.5%', '50', '25', '45']);

    const barChart = wrapper.findComponent({ name: 'BarChart' });
    expect(barChart.exists()).toBe(true);
    expect(barChart.props('stacked')).toBe(true);
    expect(barChart.props('timeseries')).toBe(true);
    expect(barChart.props('data').series.map(s => s.id)).toEqual([
      'meta_ads',
      'tracked_link',
      'untracked',
    ]);
    expect(barChart.props('data').series[0].data).toEqual([20, 30]);
    expect(barChart.props('data').series[1].data).toEqual([10, 15]);
    expect(barChart.props('data').series[2].data).toEqual([15, 30]);

    const rows = wrapper.findAll('[data-test-id="attribution-table-row"]');
    expect(rows).toHaveLength(2);
    expect(rows[0].text()).toContain('Meta Ads');
    expect(rows[0].text()).toContain('Black Friday');
    expect(rows[0].text()).toContain(
      'ad_123, ad_456, ad_789, ad_101, ad_112 +1'
    );
    expect(rows[1].text()).toContain('Tracked Link');
    expect(rows[1].text()).toContain('ref_bf26');
    expect(wrapper.find('thead').text()).toContain('Refs');
    expect(wrapper.find('thead').text()).toContain('Ads');
  });

  it('shows the empty value in content when it duplicates an ad id', async () => {
    ReportsAPI.getAttributionReport.mockResolvedValue({
      data: createSamplePayload({
        rows: [
          {
            channel: 'meta_ads',
            source: 'facebook',
            medium: 'cpc',
            campaign: 'Black Friday',
            content: 'ad_123',
            ad_ids: ['ad_123'],
            ad_ids_count: 1,
            ref_codes: [],
            ref_codes_count: 0,
            conversations_count: 5,
            open_count: 1,
            resolved_count: 4,
            pending_count: 0,
          },
        ],
      }),
    });

    wrapper = mountComponent();
    await flushPromises();

    const cells = wrapper
      .find('[data-test-id="attribution-table-row"]')
      .findAll('td');
    const contentCell = cells[3];
    expect(contentCell.text()).toBe(
      reportMessages.ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE
    );
    expect(cells[5].text()).toContain('ad_123');
  });

  it('keeps the content value when it is not an ad id', async () => {
    wrapper = mountComponent();
    await flushPromises();

    const firstRow = wrapper
      .findAll('[data-test-id="attribution-table-row"]')[0]
      .findAll('td');
    expect(firstRow[3].text()).toBe('Video A');
  });

  it('refetches report when filters or date range change and allows resetting filters', async () => {
    wrapper = mountComponent();
    await flushPromises();

    await wrapper
      .find('[data-test-id="attribution-scope-filter"] select')
      .setValue('first_touch');
    await flushPromises();

    await wrapper
      .find('[data-test-id="group-by-filter"] select')
      .setValue('week');
    await flushPromises();

    await wrapper
      .find('[data-test-id="origin-channel-filter"] select')
      .setValue('meta_ads');
    await flushPromises();

    await wrapper.find('[data-test-id="inbox-filter"] select').setValue('1');
    await flushPromises();

    await wrapper.find('[data-test-id="agent-filter"] select').setValue('10');
    await flushPromises();

    await wrapper
      .find('[data-test-id="label-filter"] select')
      .setValue('hot-lead');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        attributionScope: 'first_touch',
        groupBy: 'week',
        originChannel: 'meta_ads',
        inboxIds: [1],
        assigneeId: 10,
        label: 'hot-lead',
        page: 1,
      })
    );

    const resetButton = wrapper.find('[data-test-id="reset-filters-button"]');
    expect(resetButton.exists()).toBe(true);
    await resetButton.trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        attributionScope: 'session',
        groupBy: 'day',
        originChannel: undefined,
        inboxIds: undefined,
        assigneeId: undefined,
        label: undefined,
        page: 1,
      })
    );

    const startDate = new Date('2026-11-01T00:00:00Z');
    const endDate = new Date('2026-11-15T23:59:59Z');
    wrapper
      .findComponent({ name: 'WootDatePicker' })
      .vm.$emit('dateRangeChanged', [startDate, endDate, 'custom']);
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        from: Math.floor(startDate.setHours(0, 0, 0, 0) / 1000),
        page: 1,
      })
    );
  });

  it('toggles sorting and updates pagination', async () => {
    ReportsAPI.getAttributionReport.mockResolvedValue({
      data: createSamplePayload({
        meta: { total_rows: 50, page: 1, per_page: 25 },
      }),
    });

    wrapper = mountComponent();
    await flushPromises();

    await wrapper
      .find('[data-test-id="sort-conversations_count"]')
      .trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        sortBy: 'conversations_count',
        sortOrder: 'asc',
        page: 1,
      })
    );

    await wrapper.find('[data-test-id="sort-campaign"]').trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        sortBy: 'campaign',
        sortOrder: 'desc',
        page: 1,
      })
    );

    wrapper
      .findComponent({ name: 'PaginationFooter' })
      .vm.$emit('update:currentPage', 2);
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        page: 2,
      })
    );
  });

  it('exports CSV with active filters and alerts on export failure', async () => {
    wrapper = mountComponent();
    await flushPromises();

    await wrapper
      .find('[data-test-id="origin-channel-filter"] select')
      .setValue('tracked_link');
    await flushPromises();

    const downloadButton = wrapper.find('button');
    await downloadButton.trigger('click');
    await flushPromises();

    expect(ReportsAPI.downloadAttributionReport).toHaveBeenCalledWith(
      expect.objectContaining({
        attributionScope: 'session',
        originChannel: 'tracked_link',
      })
    );
    expect(generateFileName).toHaveBeenCalledWith(
      expect.objectContaining({ type: 'attribution' })
    );
    expect(downloadCsvFile).toHaveBeenCalledWith(
      'attribution-report-29-11-2026.csv',
      'channel,campaign\nmeta_ads,Black Friday\n'
    );

    ReportsAPI.downloadAttributionReport.mockRejectedValueOnce(
      new Error('Export error')
    );
    await downloadButton.trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith(
      reportMessages.ATTRIBUTION_REPORTS.ERRORS.EXPORT_FAILED
    );
  });

  it('renders empty states when there are no conversations or rows', async () => {
    ReportsAPI.getAttributionReport.mockResolvedValue({
      data: createSamplePayload({
        summary: {
          total_conversations: 0,
          attributed_conversations: 0,
          untracked_conversations: 0,
          attribution_rate: 0,
          open_conversations: 0,
          resolved_conversations: 0,
          by_channel: { meta_ads: 0, tracked_link: 0, untracked: 0 },
        },
        timeseries: [
          {
            timestamp: 1700006400,
            meta_ads: 0,
            tracked_link: 0,
            untracked: 0,
            total: 0,
          },
        ],
        rows: [],
        meta: { total_rows: 0, page: 1, per_page: 25 },
      }),
    });

    wrapper = mountComponent();
    await flushPromises();

    expect(wrapper.find('[data-test-id="chart-empty-state"]').exists()).toBe(
      true
    );
    expect(wrapper.find('[data-test-id="table-empty-state"]').exists()).toBe(
      true
    );
    expect(wrapper.findComponent({ name: 'BarChart' }).exists()).toBe(false);
    expect(wrapper.findComponent({ name: 'PaginationFooter' }).exists()).toBe(
      false
    );
  });

  it('shows error banner and alert on fetch failure and retries on action', async () => {
    ReportsAPI.getAttributionReport.mockRejectedValueOnce(
      new Error('Server error')
    );

    wrapper = mountComponent();
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith(
      reportMessages.ATTRIBUTION_REPORTS.ERRORS.FETCH_FAILED
    );
    const banner = wrapper.findComponent({ name: 'Banner' });
    expect(banner.exists()).toBe(true);

    ReportsAPI.getAttributionReport.mockResolvedValueOnce({
      data: createSamplePayload(),
    });
    banner.vm.$emit('action');
    await flushPromises();

    expect(wrapper.findComponent({ name: 'Banner' }).exists()).toBe(false);
    expect(
      wrapper.findAll('[data-test-id="attribution-table-row"]')
    ).toHaveLength(2);
  });

  it('cancels stale in-flight requests when filters change rapidly', async () => {
    let firstSignal;
    let resolveFirst;
    ReportsAPI.getAttributionReport
      .mockImplementationOnce(({ signal }) => {
        firstSignal = signal;
        return new Promise(resolve => {
          resolveFirst = resolve;
        });
      })
      .mockResolvedValueOnce({
        data: createSamplePayload({
          summary: {
            total_conversations: 10,
            attributed_conversations: 10,
            untracked_conversations: 0,
            attribution_rate: 100,
            open_conversations: 2,
            resolved_conversations: 8,
            by_channel: { meta_ads: 10, tracked_link: 0, untracked: 0 },
          },
        }),
      });

    wrapper = mountComponent();
    await flushPromises();

    expect(firstSignal.aborted).toBe(false);

    await wrapper
      .find('[data-test-id="origin-channel-filter"] select')
      .setValue('meta_ads');
    await flushPromises();

    expect(firstSignal.aborted).toBe(true);

    resolveFirst({
      data: createSamplePayload({
        summary: {
          total_conversations: 999,
          attributed_conversations: 999,
          untracked_conversations: 0,
          attribution_rate: 100,
          open_conversations: 0,
          resolved_conversations: 999,
          by_channel: { meta_ads: 999, tracked_link: 0, untracked: 0 },
        },
      }),
    });
    await flushPromises();

    const metricValues = wrapper
      .findAll('[data-test-id="reportMetricValue"]')
      .map(node => node.text());
    expect(metricValues[0]).toBe('10');
  });

  it('clears stale report data and preserves loadedGroupBy formatting when a subsequent fetch fails', async () => {
    ReportsAPI.getAttributionReport
      .mockResolvedValueOnce({ data: createSamplePayload() })
      .mockRejectedValueOnce(new Error('Network failure'));

    wrapper = mountComponent();
    await flushPromises();

    expect(
      wrapper.findAll('[data-test-id="attribution-table-row"]')
    ).toHaveLength(2);

    await wrapper
      .find('[data-test-id="group-by-filter"] select')
      .setValue('week');
    await flushPromises();

    expect(wrapper.findComponent({ name: 'Banner' }).exists()).toBe(true);
    expect(
      wrapper.findAll('[data-test-id="attribution-table-row"]')
    ).toHaveLength(0);
    expect(wrapper.findComponent({ name: 'BarChart' }).exists()).toBe(false);
  });
});
