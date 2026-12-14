import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createStore } from 'vuex';
import psrRecapModule from '../psrRecap';
import PsrRecapAPI from 'dashboard/api/psrRecap';

vi.mock('dashboard/api/psrRecap', () => ({
  default: {
    show: vi.fn(),
    refresh: vi.fn(),
  },
}));

const createTestStore = () =>
  createStore({
    modules: {
      psrRecap: {
        ...psrRecapModule,
        state: () => ({
          records: {},
          fetchingByConversation: {},
          refreshingByConversation: {},
        }),
      },
    },
  });

describe('psrRecap store module', () => {
  let store;

  beforeEach(() => {
    vi.clearAllMocks();
    store = createTestStore();
  });

  it('fetches recap for a conversation and stores it by conversation_id', async () => {
    const payload = {
      conversation_id: 71,
      summary_text: 'Cliente busca passeio de escuna para 4 pessoas.',
      status: 'idle',
      generated_at: '2026-12-13T22:10:00Z',
      last_message_id: 9821,
      configured: true,
      auto_enabled: true,
      eligible: false,
      skip_reason: 'cooldown',
    };
    PsrRecapAPI.show.mockResolvedValue({ data: payload });

    const result = await store.dispatch('psrRecap/fetch', 71);

    expect(PsrRecapAPI.show).toHaveBeenCalledWith(71, {
      signal: expect.any(AbortSignal),
    });
    expect(result).toEqual(payload);
    expect(store.getters['psrRecap/getRecap'](71)).toEqual(payload);
    expect(store.getters['psrRecap/isFetching'](71)).toBe(false);
  });

  it('aborts an in-flight fetch when switching conversations quickly and ignores stale responses', async () => {
    let resolveFirst;
    let firstSignal;

    PsrRecapAPI.show
      .mockImplementationOnce((_id, { signal }) => {
        firstSignal = signal;
        return new Promise(resolve => {
          resolveFirst = resolve;
        });
      })
      .mockResolvedValueOnce({
        data: {
          conversation_id: 72,
          summary_text: 'Resumo da conversa 72.',
          status: 'idle',
        },
      });

    const firstPromise = store.dispatch('psrRecap/fetch', 71);
    const secondPromise = store.dispatch('psrRecap/fetch', 72);

    await secondPromise;
    expect(firstSignal.aborted).toBe(true);

    resolveFirst({
      data: {
        conversation_id: 71,
        summary_text: 'Resumo atrasado da conversa 71.',
        status: 'idle',
      },
    });
    await firstPromise;

    expect(store.getters['psrRecap/getRecap'](71)).toBeNull();
    expect(store.getters['psrRecap/getRecap'](72)).toEqual({
      conversation_id: 72,
      summary_text: 'Resumo da conversa 72.',
      status: 'idle',
    });
  });

  it('refreshes recap and preserves existing summary_text while updating (stale-while-revalidate)', async () => {
    store.dispatch('psrRecap/upsert', {
      conversation_id: 71,
      summary_text: 'Resumo anterior válido.',
      status: 'idle',
      configured: true,
      auto_enabled: true,
    });

    PsrRecapAPI.refresh.mockResolvedValue({
      data: {
        conversation_id: 71,
        summary_text: null,
        status: 'updating',
      },
    });

    await store.dispatch('psrRecap/refresh', 71);

    expect(PsrRecapAPI.refresh).toHaveBeenCalledWith(71);
    expect(store.getters['psrRecap/getRecap'](71)).toMatchObject({
      conversation_id: 71,
      summary_text: 'Resumo anterior válido.',
      status: 'updating',
      configured: true,
      auto_enabled: true,
    });
    expect(store.getters['psrRecap/isRefreshing'](71)).toBe(false);
  });

  it('merges live ActionCable psr_recap.updated payloads without losing metadata', async () => {
    await store.dispatch('psrRecap/upsert', {
      conversation_id: 71,
      summary_text: 'Resumo antigo.',
      status: 'updating',
      configured: true,
      auto_enabled: true,
    });

    await store.dispatch('psrRecap/upsert', {
      conversation_id: 71,
      summary_text: 'Resumo atualizado via ActionCable.',
      status: 'idle',
      generated_at: '2026-12-13T22:15:00Z',
      last_message_id: 9900,
      last_error: null,
    });

    expect(store.getters['psrRecap/getRecap'](71)).toEqual({
      conversation_id: 71,
      summary_text: 'Resumo atualizado via ActionCable.',
      status: 'idle',
      generated_at: '2026-12-13T22:15:00Z',
      last_message_id: 9900,
      last_error: null,
      configured: true,
      auto_enabled: true,
    });
  });

  it('marks status as failed when fetch rejects without an existing summary', async () => {
    PsrRecapAPI.show.mockRejectedValue({
      response: { data: { error: 'request_failed' } },
    });

    await expect(store.dispatch('psrRecap/fetch', 75)).rejects.toBeTruthy();

    expect(store.getters['psrRecap/getRecap'](75)).toEqual({
      conversation_id: 75,
      status: 'failed',
      last_error: 'request_failed',
    });
    expect(store.getters['psrRecap/isFetching'](75)).toBe(false);
  });
});
