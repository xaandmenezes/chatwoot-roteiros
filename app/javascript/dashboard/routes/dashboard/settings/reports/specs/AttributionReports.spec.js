import { ref } from 'vue';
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

vi.mock('vue-router', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useRouter: () => ({
      push: vi.fn(),
    }),
    useRoute: () => ({
      params: { accountId: '1' },
    }),
  };
});

vi.mock('dashboard/api/reports', () => ({
  default: {
    getAttributionReport: vi.fn(),
    downloadAttributionReport: vi.fn(),
    getAttributionDrilldown: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('dashboard/helper/downloadHelper', () => ({
  downloadCsvFile: vi.fn(),
  generateFileName: vi.fn(({ type }) => `${type}-29-11-2026.csv`),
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
    total_leads: 120,
    tracked_leads: 75,
    tracking_rate: 62.5,
    open_quote_count: 24,
    converted_count: 18,
    conversion_rate: 15,
    previous: {
      total_leads: 100,
      tracked_leads: 60,
      tracking_rate: 60,
      open_quote_count: 30,
      converted_count: 12,
      conversion_rate: 12,
    },
    deltas: {
      total_leads: 20,
      tracked_leads: 25,
      tracking_rate: 4.2,
      open_quote_count: -20,
      converted_count: 50,
      conversion_rate: 25,
    },
  },
  funnel: {
    date_mode: 'cohort',
    configured: true,
    stages: [
      { id: 1, name: 'Em orçamento', slug: 'em-orcamento', role: 'open_quote' },
      { id: 2, name: 'Pago', slug: 'pago', role: 'converted' },
    ],
  },
  timeseries: [
    {
      timestamp: 1700006400,
      leads: 45,
      open_quote: 10,
      converted: 6,
      other_leads: 29,
      meta_ads: 20,
      tracked_link: 10,
      untracked: 15,
      total: 45,
    },
    {
      timestamp: 1700092800,
      leads: 75,
      open_quote: 14,
      converted: 12,
      other_leads: 49,
      meta_ads: 30,
      tracked_link: 15,
      untracked: 30,
      total: 75,
    },
  ],
  rows: [
    {
      view: 'origin',
      label: 'Meta Ads',
      origin_label: 'Meta Ads',
      origin_type: 'ad',
      conversations_count: 50,
      open_count: 12,
      resolved_count: 38,
      pending_count: 0,
      open_quote_count: 10,
      open_quote_rate: 20,
      converted_count: 10,
      conversion_rate: 20,
      share_of_total: 66.7,
      drilldown: {
        view: 'origin',
        origin_label: 'Meta Ads',
        origin_type: 'ad',
      },
    },
    {
      view: 'origin',
      label: 'Google Ads',
      origin_label: 'Google Ads',
      origin_type: 'tracked_link',
      conversations_count: 25,
      open_count: 8,
      resolved_count: 17,
      pending_count: 0,
      open_quote_count: 5,
      open_quote_rate: 20,
      converted_count: 4,
      conversion_rate: 16,
      share_of_total: 33.3,
      drilldown: {
        view: 'origin',
        origin_label: 'Google Ads',
        origin_type: 'tracked_link',
      },
    },
  ],
  meta: {
    total_rows: 2,
    page: 1,
    per_page: 25,
    date_mode: 'cohort',
    view: 'origin',
  },
  ...overrides,
});

const createDrilldownPayload = (overrides = {}) => ({
  meta: {
    view: 'origin',
    stage_role: 'all',
    current_page: 1,
    per_page: 25,
    total_count: 1,
    conversation_count: 1,
  },
  payload: [
    {
      record_type: 'conversation',
      occurred_at: 1700092800,
      conversation: {
        id: 101,
        display_id: 42,
        contact_id: 7,
        contact_name: 'Ana Paula',
        inbox_id: 1,
        inbox_name: 'WhatsApp Main',
        assignee_id: 10,
        assignee_name: 'Maria Silva',
        status: 'open',
        created_at: 1700092800,
        last_activity_at: 1700092900,
      },
      attribution: {
        origin_label: 'Meta Ads',
        origin_type: 'ad',
        campaign_label: 'Lookalike Views Reels',
        passeio: 'Caraíva',
        travel_month: '2026-12',
      },
    },
  ],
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
          SidePanel: {
            name: 'SidePanel',
            props: ['title', 'width'],
            emits: ['close'],
            setup(_, { expose }) {
              const isVisible = ref(false);
              expose({
                open: () => {
                  isVisible.value = true;
                },
                close: () => {
                  isVisible.value = false;
                },
              });
              return { isVisible };
            },
            template:
              '<div v-if="isVisible" data-test-id="side-panel-stub"><slot name="header" /><slot /></div>',
          },
          ReportDrilldownCard: {
            name: 'ReportDrilldownCard',
            props: ['record'],
            template:
              '<div data-test-id="drilldown-card-stub">#{{ record.conversation.display_id }} {{ record.conversation.contact_name }}</div>',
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
      data: 'Origin,Origin Type,Leads\nMeta Ads,Ad,50\n',
    });
    ReportsAPI.getAttributionDrilldown.mockResolvedValue({
      data: createDrilldownPayload(),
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

  it('renders executive funnel KPIs, stacked chart, 5 analytical tabs, origin badges, and proportional bars', async () => {
    wrapper = mountComponent();
    await flushPromises();

    const metricValues = wrapper
      .findAll('[data-test-id="funnel-kpi-value"]')
      .map(node => node.text());
    expect(metricValues).toEqual(['18', '24', '75', '120', '15%']);

    const deltaTexts = wrapper
      .findAll('[data-test-id="funnel-kpi-delta"]')
      .map(node => node.text());
    expect(deltaTexts).toEqual([
      '▲ +50%',
      '▼ -20%',
      '▲ +25%',
      '▲ +20%',
      '▲ +25%',
    ]);

    expect(wrapper.findAll('[role="tab"]')).toHaveLength(5);
    expect(
      wrapper
        .find('[data-test-id="analytical-tab-origin"]')
        .attributes('aria-selected')
    ).toBe('true');

    const rows = wrapper.findAll('[data-test-id="attribution-table-row"]');
    expect(rows).toHaveLength(2);
    expect(rows[0].text()).toContain('Meta Ads');
    expect(rows[0].text()).toContain('Ad');
    expect(rows[0].text()).toContain('66.7%');
    expect(rows[0].text()).toContain('20%');
    expect(rows[0].find('[data-test-id="row-proportional-bar"]').exists()).toBe(
      true
    );
    expect(rows[1].text()).toContain('Google Ads');
    expect(rows[1].text()).toContain('Tracked Link');
  });

  it('switches across all 5 analytical views and displays human-readable rows', async () => {
    wrapper = mountComponent();
    await flushPromises();

    ReportsAPI.getAttributionReport.mockResolvedValueOnce({
      data: createSamplePayload({
        meta: { total_rows: 1, page: 1, per_page: 25, view: 'campaigns' },
        rows: [
          {
            view: 'campaigns',
            label: 'Lookalike Views Reels',
            campaign_label: 'Lookalike Views Reels',
            content_label: '[LAL] Caraíva Normal x Balsa',
            origin_label: 'Meta Ads',
            origin_type: 'ad',
            conversations_count: 15,
            open_quote_count: 4,
            open_quote_rate: 26.7,
            converted_count: 3,
            conversion_rate: 20,
            share_of_total: 100,
            drilldown: {
              view: 'campaigns',
              campaign_label: 'Lookalike Views Reels',
              content_label: '[LAL] Caraíva Normal x Balsa',
              origin_label: 'Meta Ads',
              origin_type: 'ad',
            },
          },
        ],
      }),
    });

    await wrapper
      .find('[data-test-id="analytical-tab-campaigns"]')
      .trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({ view: 'campaigns', page: 1 })
    );
    expect(wrapper.find('[data-test-id="row-content-label"]').text()).toBe(
      '[LAL] Caraíva Normal x Balsa'
    );

    ReportsAPI.getAttributionReport.mockResolvedValueOnce({
      data: createSamplePayload({
        meta: {
          total_rows: 1,
          page: 1,
          per_page: 25,
          view: 'first_touch_bridge',
        },
        rows: [
          {
            view: 'first_touch_bridge',
            label: 'Instagram → Site PSR',
            first_touch_label: 'Instagram',
            bridge_label: 'Site PSR',
            conversations_count: 12,
            open_quote_count: 3,
            open_quote_rate: 25,
            converted_count: 2,
            conversion_rate: 16.7,
            share_of_total: 100,
            drilldown: {
              view: 'first_touch_bridge',
              first_touch_label: 'Instagram',
              bridge_label: 'Site PSR',
            },
          },
        ],
      }),
    });

    await wrapper
      .find('[data-test-id="analytical-tab-first_touch_bridge"]')
      .trigger('click');
    await flushPromises();

    expect(wrapper.find('[data-test-id="row-drilldown-trigger"]').text()).toBe(
      'Instagram → Site PSR'
    );

    ReportsAPI.getAttributionReport.mockResolvedValueOnce({
      data: createSamplePayload({
        meta: { total_rows: 1, page: 1, per_page: 25, view: 'passeio' },
        rows: [
          {
            view: 'passeio',
            label: 'Caraíva',
            passeio: 'Caraíva',
            conversations_count: 20,
            open_quote_count: 5,
            open_quote_rate: 25,
            converted_count: 6,
            conversion_rate: 30,
            share_of_total: 100,
            drilldown: { view: 'passeio', passeio: 'Caraíva' },
          },
        ],
      }),
    });

    await wrapper
      .find('[data-test-id="analytical-tab-passeio"]')
      .trigger('click');
    await flushPromises();
    expect(wrapper.find('[data-test-id="row-drilldown-trigger"]').text()).toBe(
      'Caraíva'
    );

    ReportsAPI.getAttributionReport.mockResolvedValueOnce({
      data: createSamplePayload({
        meta: { total_rows: 1, page: 1, per_page: 25, view: 'travel_month' },
        rows: [
          {
            view: 'travel_month',
            label: '2026-12',
            travel_month: '2026-12',
            conversations_count: 18,
            open_quote_count: 4,
            open_quote_rate: 22.2,
            converted_count: 5,
            conversion_rate: 27.8,
            share_of_total: 100,
            drilldown: { view: 'travel_month', travel_month: '2026-12' },
          },
        ],
      }),
    });

    await wrapper
      .find('[data-test-id="analytical-tab-travel_month"]')
      .trigger('click');
    await flushPromises();
    expect(wrapper.find('[data-test-id="row-drilldown-trigger"]').text()).toBe(
      '2026-12'
    );
  });

  it('opens drill-down drawer on row and converted-count click and filters by stage role', async () => {
    wrapper = mountComponent();
    await flushPromises();

    await wrapper
      .findAll('[data-test-id="row-drilldown-trigger"]')[0]
      .trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionDrilldown).toHaveBeenCalledWith(
      expect.objectContaining({
        view: 'origin',
        origin_label: 'Meta Ads',
        origin_type: 'ad',
        stageRole: 'all',
        page: 1,
      })
    );
    expect(
      wrapper.find('[data-test-id="attribution-drilldown-drawer"]').exists()
    ).toBe(true);
    expect(wrapper.find('[data-test-id="drilldown-card-stub"]').text()).toBe(
      '#42 Ana Paula'
    );

    await wrapper
      .find('[data-test-id="drilldown-stage-converted"]')
      .trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionDrilldown).toHaveBeenLastCalledWith(
      expect.objectContaining({
        view: 'origin',
        origin_label: 'Meta Ads',
        origin_type: 'ad',
        stageRole: 'converted',
      })
    );

    await wrapper
      .findAll('[data-test-id="row-open-quote-trigger"]')[1]
      .trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionDrilldown).toHaveBeenLastCalledWith(
      expect.objectContaining({
        view: 'origin',
        origin_label: 'Google Ads',
        origin_type: 'tracked_link',
        stageRole: 'open_quote',
      })
    );
  });

  it('switches between cohort and closed_at modes and updates chart series and title', async () => {
    wrapper = mountComponent();
    await flushPromises();

    expect(wrapper.find('[data-test-id="chart-title"]').text()).toBe(
      reportMessages.ATTRIBUTION_REPORTS.CHART.COHORT_TITLE
    );

    ReportsAPI.getAttributionReport.mockResolvedValueOnce({
      data: createSamplePayload({
        funnel: { date_mode: 'closed_at', configured: true, stages: [] },
        timeseries: [
          { timestamp: 1700006400, converted: 3, open_quote: 1, total: 3 },
          { timestamp: 1700092800, converted: 7, open_quote: 2, total: 7 },
        ],
      }),
    });

    await wrapper.find('[data-test-id="date-mode-closed-at"]').trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        dateMode: 'closed_at',
        view: 'origin',
        page: 1,
      })
    );
    expect(wrapper.find('[data-test-id="chart-title"]').text()).toBe(
      reportMessages.ATTRIBUTION_REPORTS.CHART.CLOSED_AT_TITLE
    );
  });

  it('shows unconfigured funnel banner and handles null deltas without division artifacts', async () => {
    ReportsAPI.getAttributionReport.mockResolvedValue({
      data: createSamplePayload({
        funnel: { date_mode: 'cohort', configured: false, stages: [] },
        summary: {
          ...createSamplePayload().summary,
          deltas: {
            total_leads: null,
            tracked_leads: 0,
            tracking_rate: 0,
            open_quote_count: null,
            converted_count: null,
            conversion_rate: null,
          },
        },
      }),
    });

    wrapper = mountComponent();
    await flushPromises();

    expect(
      wrapper.find('[data-test-id="funnel-unconfigured-banner"]').exists()
    ).toBe(true);
    const deltaTexts = wrapper
      .findAll('[data-test-id="funnel-kpi-delta"]')
      .map(node => node.text());
    expect(deltaTexts).toEqual(['—', '—', '0%', '—', '—']);
  });

  it('refetches report when filters change and allows resetting filters', async () => {
    wrapper = mountComponent();
    await flushPromises();

    await wrapper
      .find('[data-test-id="attribution-scope-filter"] select')
      .setValue('first_touch');
    await flushPromises();

    await wrapper
      .find('[data-test-id="origin-channel-filter"] select')
      .setValue('meta_ads');
    await flushPromises();

    await wrapper.find('[data-test-id="inbox-filter"] select').setValue('1');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        attributionScope: 'first_touch',
        originChannel: 'meta_ads',
        inboxIds: [1],
        view: 'origin',
        page: 1,
      })
    );

    await wrapper
      .find('[data-test-id="reset-filters-button"]')
      .trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        dateMode: 'cohort',
        attributionScope: 'session',
        originChannel: undefined,
        inboxIds: undefined,
        page: 1,
      })
    );
  });

  it('toggles sorting and updates pagination', async () => {
    ReportsAPI.getAttributionReport.mockResolvedValue({
      data: createSamplePayload({
        meta: { total_rows: 50, page: 1, per_page: 25, view: 'origin' },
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

    await wrapper.find('[data-test-id="sort-label"]').trigger('click');
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({
        sortBy: 'label',
        sortOrder: 'desc',
        page: 1,
      })
    );

    wrapper
      .findComponent({ name: 'PaginationFooter' })
      .vm.$emit('update:currentPage', 2);
    await flushPromises();

    expect(ReportsAPI.getAttributionReport).toHaveBeenLastCalledWith(
      expect.objectContaining({ page: 2 })
    );
  });

  it('exports CSV for active tab and alerts on export failure', async () => {
    wrapper = mountComponent();
    await flushPromises();

    await wrapper
      .find('[data-test-id="analytical-tab-passeio"]')
      .trigger('click');
    await flushPromises();

    const downloadButton = wrapper.find('button');
    await downloadButton.trigger('click');
    await flushPromises();

    expect(ReportsAPI.downloadAttributionReport).toHaveBeenCalledWith(
      expect.objectContaining({
        dateMode: 'cohort',
        view: 'passeio',
        attributionScope: 'session',
      })
    );
    expect(generateFileName).toHaveBeenCalledWith(
      expect.objectContaining({ type: 'attribution-passeio' })
    );
    expect(downloadCsvFile).toHaveBeenCalledWith(
      'attribution-passeio-29-11-2026.csv',
      'Origin,Origin Type,Leads\nMeta Ads,Ad,50\n'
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

  it('shows error banner on fetch failure and retries on action', async () => {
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
      .findAll('[data-test-id="funnel-kpi-value"]')
      .map(node => node.text());
    expect(metricValues[3]).toBe('10');
  });
});
