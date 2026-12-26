import axios from 'axios';
import {
  actions,
  getters,
  mutations,
  state as initialState,
} from '../../whatsappGroupsSummary';
import types from '../../../mutation-types';

const commit = vi.fn();
global.axios = axios;
vi.mock('axios');

describe('whatsappGroupsSummary store', () => {
  beforeEach(() => {
    commit.mockClear();
    axios.get.mockReset();
  });

  describe('#actions', () => {
    it('commits summary payload when API succeeds', async () => {
      const payload = {
        unread_groups_count: 3,
        latest_group: {
          id: 42,
          name: 'Operação Passeios VIP',
          last_activity_at: 1766756800,
          unread_count: 2,
          last_message: { content: 'Transfer adiantou' },
        },
      };
      axios.get.mockResolvedValue({ data: { payload } });

      await actions.get({ commit });

      expect(axios.get).toHaveBeenCalledWith(
        '/api/v1/conversations/whatsapp_groups_summary'
      );
      expect(commit.mock.calls).toEqual([
        [types.SET_WHATSAPP_GROUPS_SUMMARY, payload],
      ]);
    });

    it('ignores stale responses resolved after clear', async () => {
      let resolveRequest;
      axios.get.mockImplementation(
        () =>
          new Promise(resolve => {
            resolveRequest = resolve;
          })
      );

      const pending = actions.get({ commit });
      actions.clear({ commit });
      resolveRequest({
        data: { payload: { unread_groups_count: 2, latest_group: { id: 1 } } },
      });
      await pending;

      expect(commit.mock.calls).toEqual([
        [types.CLEAR_WHATSAPP_GROUPS_SUMMARY],
      ]);
    });

    it('does not commit on API failure', async () => {
      axios.get.mockRejectedValue(new Error('Network error'));

      await actions.get({ commit });

      expect(commit).not.toHaveBeenCalled();
    });
  });

  describe('#mutations and #getters', () => {
    it('sets and clears summary state cleanly', () => {
      const state = { ...initialState };
      const latestGroup = { id: 7, name: 'Financeiro Reservas' };

      mutations[types.SET_WHATSAPP_GROUPS_SUMMARY](state, {
        unread_groups_count: '4',
        latest_group: latestGroup,
      });

      expect(getters.getUnreadGroupsCount(state)).toBe(4);
      expect(getters.getLatestGroup(state)).toEqual(latestGroup);
      expect(getters.getHasFetched(state)).toBe(true);

      mutations[types.CLEAR_WHATSAPP_GROUPS_SUMMARY](state);

      expect(getters.getUnreadGroupsCount(state)).toBe(0);
      expect(getters.getLatestGroup(state)).toBeNull();
      expect(getters.getHasFetched(state)).toBe(false);
    });
  });
});
