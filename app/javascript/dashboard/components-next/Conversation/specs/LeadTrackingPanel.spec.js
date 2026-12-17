import { describe, it, expect, beforeEach, vi } from 'vitest';
import { mount, flushPromises } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import LeadTrackingPanel from '../LeadTrackingPanel.vue';
import LeadTrackingAPI from 'dashboard/api/conversations/leadTracking';

vi.mock('dashboard/api/conversations/leadTracking', () => ({
  default: {
    get: vi.fn(),
  },
}));

const i18n = createI18n({
  legacy: false,
  locale: 'en',
  messages: {
    en: {
      CONTACT_PANEL: {
        LEAD_TRACKING: {
          TITLE: 'Attendance & shift tracking',
          LOADING: 'Loading history...',
          ACTIVE_SHIFT: 'Active shift: {shift} · {name}',
          PARTICIPANTS: 'Agents who worked on this lead',
          MESSAGES_COUNT: '{count} msgs',
          STAGE_HISTORY: 'Stage transitions',
        },
      },
    },
  },
});

describe('LeadTrackingPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    LeadTrackingAPI.get.mockResolvedValue({
      data: {
        participants: [
          { id: 1, name: 'Ana Vendas', messages_count: 4, thumbnail: '' },
          { id: 2, name: 'Camila Pós', messages_count: 2, thumbnail: '' },
        ],
        stage_history: [
          {
            id: 10,
            stage_name: 'Negociação',
            actor_name: 'Ana Vendas',
            shift_name: 'Manhã',
            shift_window: '06:30-14:00',
          },
        ],
        current_shift: {
          available: true,
          plantonista_atual: {
            turno_nome: 'Manhã',
            chatwoot_agent_name: 'Camila Pós',
          },
        },
      },
    });
  });

  it('loads and displays active shift, participating agents, and stage history when expanded', async () => {
    const wrapper = mount(LeadTrackingPanel, {
      props: { conversationId: 99 },
      global: { plugins: [i18n] },
    });

    await wrapper.find('[data-testid="lead-tracking-toggle"]').trigger('click');
    await flushPromises();

    expect(LeadTrackingAPI.get).toHaveBeenCalledWith(99);
    expect(
      wrapper.find('[data-testid="lead-tracking-shift"]').text()
    ).toContain('Manhã');
    expect(
      wrapper.findAll('[data-testid="lead-tracking-participant"]')
    ).toHaveLength(2);
    expect(
      wrapper.find('[data-testid="lead-tracking-stage"]').text()
    ).toContain('06:30-14:00');
  });
});
