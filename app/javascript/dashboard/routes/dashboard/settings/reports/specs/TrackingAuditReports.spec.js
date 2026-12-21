import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import TrackingAuditReports from '../TrackingAuditReports.vue';
import ReportsAPI from 'dashboard/api/reports';
import { useAlert } from 'dashboard/composables';

withFullI18n();

const pushMock = vi.fn();

vi.mock('vue-router', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useRouter: () => ({ push: pushMock }),
    useRoute: () => ({ params: { accountId: '7' } }),
  };
});

vi.mock('dashboard/api/reports', () => ({
  default: {
    getTrackingAuditReport: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const createAuditPayload = (overrides = {}) => ({
  summary: {
    total_conversations: 20,
    tracked_conversations: 16,
    unknown_conversations: 4,
    tracking_coverage_rate: 80,
    ref_code_count: 6,
    temporal_window_count: 2,
    click_matched_count: 8,
    click_candidates_count: 8,
    click_match_rate: 50,
    ref_code_preservation_rate: 75,
    compared_count: 5,
    aligned_count: 4,
    divergent_count: 1,
    alignment_rate: 80,
    unresolved_lid_count: 2,
  },
  quality: {
    automatic_origin_count: 15,
    declared_only_count: 1,
    verified_ref_code_count: 5,
    unverified_ref_code_count: 1,
    unchecked_ref_code_count: 0,
    ref_code_verification_rate: 83.3,
    generic_tracked_link_count: 1,
    with_campaign_count: 10,
    campaign_coverage_rate: 62.5,
    with_creative_count: 8,
    creative_coverage_rate: 50,
    conflicting_signals_count: 1,
  },
  layers: [
    { key: 'ref_code', confidence: 99, count: 6, percentage: 30 },
    { key: 'ad_payload', confidence: 95, count: 4, percentage: 20 },
    { key: 'attribution_rule', confidence: 85, count: 3, percentage: 15 },
    { key: 'temporal_window', confidence: 65, count: 2, percentage: 10 },
    { key: 'tag_map', confidence: 55, count: 1, percentage: 5 },
    { key: 'unknown', confidence: 0, count: 4, percentage: 20 },
  ],
  alignment_matrix: {
    configured: true,
    tracked_origins: ['Google Ads', 'Meta Ads'],
    manual_origins: ['Google Ads'],
    cells: [
      {
        tracked_origin: 'Google Ads',
        manual_origin: 'Google Ads',
        count: 4,
        aligned: true,
      },
      {
        tracked_origin: 'Meta Ads',
        manual_origin: 'Google Ads',
        count: 1,
        aligned: false,
      },
    ],
    totals: { compared: 5, aligned: 4, divergent: 1, alignment_rate: 80 },
  },
  samples: {
    divergent: [
      {
        id: 101,
        display_id: 501,
        contact_name: 'Maria Clara',
        inbox_name: 'WhatsApp',
        assignee_name: 'Ana',
        created_at: 1700000000,
        tracked_origin: 'Meta Ads',
        manual_origin: 'Google Ads',
        resolution_method: 'ad_payload',
        confidence: 95,
      },
    ],
    unknown: [
      {
        id: 102,
        display_id: 502,
        contact_name: 'Carlos',
        inbox_name: 'WhatsApp',
        assignee_name: null,
        created_at: 1700000000,
        labels: ['vip'],
      },
    ],
    unresolved_lid: [
      {
        id: 103,
        display_id: 503,
        contact_id: 33,
        contact_name: 'Lead LID',
        lid_identifier: '12345678901234@lid',
        inbox_name: 'WhatsApp',
        assignee_name: null,
        created_at: 1700000000,
        origin_label: 'Site PSR',
        resolution_method: 'ref_code',
      },
    ],
    conflicts: [
      {
        id: 104,
        display_id: 504,
        contact_name: 'Lead Conflito',
        inbox_name: 'WhatsApp',
        assignee_name: 'Ana',
        created_at: 1700000000,
        origin_label: 'Meta Ads',
        ad_conflict: true,
        timing_anomaly: false,
      },
    ],
    unverified_ref: [
      {
        id: 105,
        display_id: 505,
        contact_name: 'Lead Unverified',
        inbox_name: 'WhatsApp',
        assignee_name: null,
        created_at: 1700000000,
        origin_label: 'Link rastreado',
        ref_code: 'BAD1',
      },
    ],
  },
  ...overrides,
});

describe('TrackingAuditReports.vue', () => {
  let wrapper;

  const mountComponent = () => {
    const store = createStore({
      getters: {
        'inboxes/getInboxes': () => [{ id: 1, name: 'WhatsApp' }],
      },
    });
    store.dispatch = vi.fn();

    return mount(TrackingAuditReports, {
      global: {
        plugins: [store],
        stubs: {
          WootDatePicker: {
            name: 'WootDatePicker',
            props: ['dateRange', 'rangeType'],
            emits: ['dateRangeChanged'],
            template: '<div data-test-id="date-picker-stub" />',
          },
        },
      },
    });
  };

  beforeEach(() => {
    vi.clearAllMocks();
    ReportsAPI.getTrackingAuditReport.mockResolvedValue({
      data: createAuditPayload(),
    });
  });

  afterEach(() => {
    wrapper?.unmount();
  });

  it('renders health KPIs, 5-layer distribution, alignment matrix, and clickable conversation links', async () => {
    wrapper = mountComponent();
    await flushPromises();

    const kpiValues = wrapper
      .findAll('[data-test-id="audit-kpi-value"]')
      .map(node => node.text());
    expect(kpiValues).toEqual(['80%', '75%', '50%', '80%']);

    expect(wrapper.findAll('[data-test-id="audit-layer-row"]')).toHaveLength(6);
    expect(wrapper.findAll('[data-test-id="audit-quality-card"]')).toHaveLength(
      4
    );
    expect(wrapper.findAll('[data-test-id="audit-matrix-row"]')).toHaveLength(
      2
    );

    const divergentLink = wrapper.find('[data-test-id="audit-sample-link"]');
    expect(divergentLink.attributes('href')).toBe(
      '/app/accounts/7/conversations/501'
    );
    expect(divergentLink.text()).toContain('Meta Ads');
    expect(divergentLink.text()).toContain('Google Ads');

    await wrapper
      .find('[data-test-id="audit-sample-tab-unknown"]')
      .trigger('click');
    const unknownLink = wrapper.find('[data-test-id="audit-sample-link"]');
    expect(unknownLink.attributes('href')).toBe(
      '/app/accounts/7/conversations/502'
    );
    expect(unknownLink.text()).toContain('vip');

    await wrapper
      .find('[data-test-id="audit-sample-tab-unresolved_lid"]')
      .trigger('click');
    const lidLink = wrapper.find('[data-test-id="audit-sample-link"]');
    expect(lidLink.attributes('href')).toBe(
      '/app/accounts/7/conversations/503'
    );
    expect(lidLink.text()).toContain('12345678901234@lid');

    await wrapper
      .find('[data-test-id="audit-sample-tab-conflicts"]')
      .trigger('click');
    const conflictLink = wrapper.find('[data-test-id="audit-sample-link"]');
    expect(conflictLink.attributes('href')).toBe(
      '/app/accounts/7/conversations/504'
    );
    expect(conflictLink.text()).toContain('Meta Ads');

    await wrapper
      .find('[data-test-id="audit-sample-tab-unverified_ref"]')
      .trigger('click');
    const unverifiedLink = wrapper.find('[data-test-id="audit-sample-link"]');
    expect(unverifiedLink.attributes('href')).toBe(
      '/app/accounts/7/conversations/505'
    );
    expect(unverifiedLink.text()).toContain('#BAD1');
  });

  it('refetches when inbox filter changes and handles unconfigured origin mappings', async () => {
    ReportsAPI.getTrackingAuditReport.mockResolvedValueOnce({
      data: createAuditPayload({
        alignment_matrix: {
          configured: false,
          tracked_origins: [],
          manual_origins: [],
          cells: [],
          totals: { compared: 0, aligned: 0, divergent: 0, alignment_rate: 0 },
        },
      }),
    });

    wrapper = mountComponent();
    await flushPromises();

    expect(
      wrapper.find('[data-test-id="audit-matrix-unconfigured"]').exists()
    ).toBe(true);

    await wrapper
      .find('[data-test-id="audit-inbox-filter"] select')
      .setValue('1');
    await flushPromises();

    expect(ReportsAPI.getTrackingAuditReport).toHaveBeenLastCalledWith(
      expect.objectContaining({ inboxIds: [1] })
    );
  });

  it('shows error banner and alert on fetch failure', async () => {
    ReportsAPI.getTrackingAuditReport.mockRejectedValueOnce(new Error('Boom'));

    wrapper = mountComponent();
    await flushPromises();

    expect(useAlert).toHaveBeenCalled();
    expect(wrapper.findComponent({ name: 'Banner' }).exists()).toBe(true);
  });
});
