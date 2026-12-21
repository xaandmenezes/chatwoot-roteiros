import { flushPromises, mount } from '@vue/test-utils';
import { vi } from 'vitest';
import LeadAttributionCard from '../LeadAttributionCard.vue';
import psrAttributionAPI from 'dashboard/api/psrAttribution';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, params) => (params ? `${key}:${JSON.stringify(params)}` : key),
    locale: { value: 'pt_BR' },
  }),
}));

vi.mock('dashboard/api/psrAttribution', () => ({
  default: {
    get: vi.fn(),
  },
}));

const createDeferred = () => {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
};

const POPULATED_PAYLOAD = {
  attribution: {
    id: 1,
    resolution_method: 'ref_code',
    confidence: 99,
    origin_channel: 'tracked_link',
    origin_label: 'Link Rastreado (Instagram)',
    route_name: 'Instagram Bio -> WhatsApp',
    route_slug: 'ig-bio-wa',
    ref_code: 'ABCD',
    utm_source: 'instagram',
    utm_medium: 'bio',
    utm_campaign: 'verao_2027_raw',
    campaign_label: 'Verão 2027',
    utm_content: 'reels_01',
    content_label: 'Reels 01 — Lancha',
    passeio: 'Ilha Grande VIP',
    travel_month: '2027-01',
    landing_path: '/passeios/ilha-grande',
    sticky_hit: true,
    click_to_message_seconds: 192,
  },
  journey: [
    {
      kind: 'first_touch',
      label: 'Primeiro toque no site',
      detail: 'instagram / bio',
      at: '2026-11-30T14:00:00Z',
    },
    {
      kind: 'click',
      label: 'Clique no link rastreado',
      detail: '#ABCD',
      at: '2026-11-30T14:01:00Z',
    },
    {
      kind: 'whatsapp_entry',
      label: 'Entrada no WhatsApp',
      detail: 'Olá, quero saber sobre Ilha Grande',
      at: '2026-11-30T14:04:12Z',
    },
    {
      kind: 'stage_transition',
      label: 'Etapa: Em orçamento',
      detail: 'orcamento-enviado',
      at: '2026-11-30T14:10:00Z',
    },
  ],
  touches: [],
};

const mountCard = (conversationId = 101) =>
  mount(LeadAttributionCard, {
    props: { conversationId },
  });

describe('LeadAttributionCard', () => {
  beforeEach(() => {
    psrAttributionAPI.get.mockReset();
  });

  it('renders populated attribution card with badges, fields, duration, and journey timeline', async () => {
    psrAttributionAPI.get.mockResolvedValue({ data: POPULATED_PAYLOAD });

    const wrapper = mountCard(101);
    await flushPromises();

    expect(psrAttributionAPI.get).toHaveBeenCalledWith(101, {
      signal: expect.any(AbortSignal),
    });

    const text = wrapper.text();
    expect(text).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.REF_CODE'
    );
    expect(text).toContain('99%');
    expect(text).toContain('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.STICKY_5D');
    expect(text).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.REF_BADGE:{"code":"ABCD"}'
    );

    expect(text).toContain('Link Rastreado (Instagram)');
    expect(text).toContain('Instagram Bio -> WhatsApp');
    expect(text).toContain('Verão 2027');
    expect(text).toContain('verao_2027_raw');
    expect(text).toContain('Reels 01 — Lancha');
    expect(text).toContain('Ilha Grande VIP');
    expect(text).toContain('2027-01');
    expect(text).toContain('/passeios/ilha-grande');
    expect(text).toContain('3m 12s');

    const timelineItems = wrapper.findAll('ol > li');
    expect(timelineItems).toHaveLength(4);
    expect(timelineItems[0].text()).toContain('Primeiro toque no site');
    expect(timelineItems[0].text()).toContain('instagram / bio');
    expect(timelineItems[0].find('time').attributes('datetime')).toBe(
      '2026-11-30T14:00:00Z'
    );
    expect(timelineItems[2].text()).toContain('Entrada no WhatsApp');
    expect(timelineItems[3].text()).toContain('Etapa: Em orçamento');
    expect(
      timelineItems[3].find('span[aria-hidden="true"]').classes()
    ).toContain('bg-n-amber-9');
  });

  it('omits blank fields and optional badges when not present', async () => {
    psrAttributionAPI.get.mockResolvedValue({
      data: {
        attribution: {
          id: 2,
          resolution_method: 'temporal_window',
          confidence: 65,
          origin_label: 'Meta Ads',
          route_name: null,
          ref_code: '',
          campaign_label: 'Campanha Principal',
          utm_campaign: 'Campanha Principal',
          content_label: '',
          passeio: null,
          travel_month: '',
          landing_path: null,
          sticky_hit: false,
          click_to_message_seconds: 42,
        },
        journey: [],
        touches: [],
      },
    });

    const wrapper = mountCard(202);
    await flushPromises();

    const text = wrapper.text();
    expect(text).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.TEMPORAL_WINDOW'
    );
    expect(text).toContain('65%');
    expect(text).toContain('Meta Ads');
    expect(text).toContain('Campanha Principal');
    expect(text).toContain('42s');

    expect(text).not.toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.STICKY_5D'
    );
    expect(text).not.toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.REF_BADGE'
    );
    expect(text).not.toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.ROUTE'
    );
    expect(text).not.toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.TOUR'
    );
    expect(text).not.toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.TRAVEL_MONTH'
    );
    expect(text).not.toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.LANDING_PATH'
    );
    expect(wrapper.find('ol').exists()).toBe(false);
    expect(wrapper.findAll('dd')).toHaveLength(3);
  });

  it('renders neutral empty state when attribution is null', async () => {
    psrAttributionAPI.get.mockResolvedValue({
      data: {
        attribution: null,
        journey: [],
        touches: [],
      },
    });

    const wrapper = mountCard(303);
    await flushPromises();

    expect(wrapper.text()).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.EMPTY'
    );
    expect(wrapper.find('dl').exists()).toBe(false);
    expect(wrapper.find('ol').exists()).toBe(false);
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
  });

  it('renders error state and retries when clicking retry button', async () => {
    psrAttributionAPI.get
      .mockRejectedValueOnce(new Error('Network error'))
      .mockResolvedValueOnce({ data: POPULATED_PAYLOAD });

    const wrapper = mountCard(404);
    await flushPromises();

    expect(wrapper.find('[role="alert"]').exists()).toBe(true);
    expect(wrapper.text()).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.ERROR'
    );

    await wrapper.find('button').trigger('click');
    await flushPromises();

    expect(psrAttributionAPI.get).toHaveBeenCalledTimes(2);
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    expect(wrapper.text()).toContain('Link Rastreado (Instagram)');
  });

  it('ignores stale in-flight responses when switching conversations quickly', async () => {
    const firstRequest = createDeferred();
    const secondRequest = createDeferred();
    const signals = [];

    psrAttributionAPI.get.mockImplementation((id, { signal }) => {
      signals.push(signal);
      return id === 10 ? firstRequest.promise : secondRequest.promise;
    });

    const wrapper = mountCard(10);
    expect(signals[0].aborted).toBe(false);

    await wrapper.setProps({ conversationId: 20 });
    expect(signals[0].aborted).toBe(true);
    expect(signals[1].aborted).toBe(false);

    secondRequest.resolve({
      data: {
        attribution: {
          id: 20,
          resolution_method: 'ad_payload',
          confidence: 95,
          origin_label: 'Conversa 20',
          click_to_message_seconds: 0,
        },
        journey: [],
      },
    });
    await flushPromises();

    expect(wrapper.text()).toContain('Conversa 20');
    expect(wrapper.text()).toContain('0s');

    // Late resolution for conversation 10 must not overwrite conversation 20
    firstRequest.resolve({
      data: {
        attribution: {
          id: 10,
          resolution_method: 'tag_map',
          confidence: 55,
          origin_label: 'Conversa 10 Obsoleta',
        },
        journey: [],
      },
    });
    await flushPromises();

    expect(wrapper.text()).toContain('Conversa 20');
    expect(wrapper.text()).not.toContain('Conversa 10 Obsoleta');
  });

  it('shows distinct first touch origin and unverified ref badge when present', async () => {
    psrAttributionAPI.get.mockResolvedValue({
      data: {
        attribution: {
          id: 30,
          resolution_method: 'ref_code',
          confidence: 90,
          origin_label: 'Google Ads',
          route_name: 'Site PSR',
          ref_code: 'UNVF',
          ref_code_verified: false,
          first_touch: {
            origin_label: 'Google Orgânico',
          },
        },
        journey: [],
        touches: [],
      },
    });

    const wrapper = mountCard(30);
    await flushPromises();

    const text = wrapper.text();
    expect(text).toContain('Google Ads');
    expect(text).toContain('Google Orgânico');
    expect(text).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.FIRST_TOUCH'
    );
    expect(text).toContain(
      'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.UNVERIFIED_REF'
    );
  });
});
